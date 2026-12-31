-- Offline tests for the pure helpers of the Auction House side panel's house row (Agio_AH/UI/SideChartPanel.lua):
-- the age line from ageSec (and its whole-day fallback), the live "now", the neutral mode decision, the figures and the
-- rows of the block (#266). The widget checks run in scripts/ui_smoke.lua.
-- Loaded by tests/run.lua after SideChartPanel:
--   assert(loadfile("../tests/ah_house_row.lua"))()(Test, AssertEq, AssertTrue)
-- Every global and Agio table the tests replace is restored, also when a test fails.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local SideChart = Agio.UI.SideChartPanel
	assert(SideChart and SideChart.FormatAge, "ah_house_row: Agio_AH/UI/SideChartPanel.lua must load first")

	local KEY = "i:990301"

	-- Runs fn with the given table fields replaced, restoring them afterwards (also when fn fails).
	local function WithFields(tbl, fields, fn)
		local saved = {}
		for k, v in pairs(fields) do
			saved[k] = tbl[k]
			tbl[k] = v
		end
		local ok, err = pcall(fn)
		for k in pairs(fields) do
			tbl[k] = saved[k]
		end
		if not ok then
			error(err, 0)
		end
	end

	local function Say(key, ...)
		return Agio.Strings.T("ah", key, ...)
	end

	Test("house row age: minutes, hours and days from ageSec, under an hour, under a day and over", function()
		AssertEq(SideChart.FormatAge({ ageSec = 600 }, false), Say("age_minutes", 10), "ten minutes")
		AssertEq(SideChart.FormatAge({ ageSec = 30 }, false), Say("age_minutes", 1), "under a minute reads one minute")
		AssertEq(SideChart.FormatAge({ ageSec = 7200 }, false), Say("age_hours", 2), "two hours")
		AssertEq(SideChart.FormatAge({ ageSec = 3 * 86400 + 5 }, false), Say("age_days", 3), "three days")
	end)

	Test("house row age: without ageSec the whole days are the fallback, and under a day it says so", function()
		AssertEq(SideChart.FormatAge({ ageDays = 2 }, false), Say("age_days", 2), "two whole days")
		AssertEq(SideChart.FormatAge({ ageDays = 0 }, false), Say("age_under_day"), "a day key of today")
		AssertEq(SideChart.FormatAge({}, false), nil, "no age at all")
		AssertEq(SideChart.FormatAge(nil, false), nil, "no price, no age")
	end)

	Test("house row age: a live price reads now, whatever its age", function()
		AssertEq(SideChart.FormatAge({ ageSec = 3 * 86400 }, true), Say("age_now"), "live reads now")
		AssertEq(SideChart.FormatAge(nil, true), Say("age_now"), "live reads now without a price row")
	end)

	Test("neutral mode: only the open neutral house takes the chart away", function()
		local AH = Agio.AH
		WithFields(AH, { GetOpenHouse = function() return "neutral" end }, function()
			AssertEq(SideChart.IsNeutralMode(), true, "neutral open")
		end)
		WithFields(AH, { GetOpenHouse = function() return "faction" end }, function()
			AssertEq(SideChart.IsNeutralMode(), false, "the own house open is the chart mode")
		end)
		WithFields(AH, { GetOpenHouse = function() return nil end }, function()
			AssertEq(SideChart.IsNeutralMode(), false, "the Auction House closed is the chart mode")
		end)
	end)

	Test("neutral figures: the break-even reads the own house's reference at the neutral cut", function()
		local PE = Agio.PriceEngine
		local Money = Agio.Money
		WithFields(PE, {
			GetHouseStats = function() return { lowest = 1, typical = 1, longTerm = 2, asOfDay = 20000 } end,
			GetReference = function(key)
				AssertEq(key, KEY, "the own reference is asked for the item")
				return 4000
			end,
			-- The own house's latest reading is 9000: the break-even must not read it (it reads the reference).
			GetHousePrices = function()
				return { own = "horde", open = "neutral", horde = { copper = 9000, ageSec = 600, source = "scan" } }
			end,
		}, function()
			local f = SideChart.FiguresOf(KEY, "neutral")
			AssertEq(f.breakEven, Money.BreakEven(4000, Money.CutPctFor("neutral")),
				"break-even of the own house's reference (GetReference)")
			AssertEq(f.stats.longTerm, 2, "the stats are passed on")
		end)
	end)

	Test("neutral figures: no stats and no own price read as nothing, never as an invented value", function()
		local PE = Agio.PriceEngine
		WithFields(PE, {
			GetHouseStats = function() return nil end,
			GetReference = function() return nil end,
		}, function()
			local f = SideChart.FiguresOf(KEY, "neutral")
			AssertEq(f.stats, nil, "no stats")
			AssertEq(f.breakEven, nil, "no break-even without the own reference")
		end)
	end)

	-- ---------------------------------------------------------------------------
	-- The side panel's house row and its live update, on a frame-tree stub (the contract of tests/ah_chart_empty_state.lua):
	-- the cell texts are read back with GetText.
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
	function Methods:SetTexture(tex) self.__texture = (tex ~= nil and tex ~= "" and tex ~= 0) and tex or nil end
	function Methods:GetTexture() return self.__texture end
	function Methods:CreateTexture(_, layer) return NewWidget("Texture", layer, self) end
	function Methods:CreateMaskTexture(_, layer) return NewWidget("MaskTexture", layer, self) end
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
	function Methods:GetStringWidth() return 0 end
	function Methods:GetStringHeight() return 0 end

	-- Every other WoW widget method (SetPoint, SetJustifyH, GetStringWidth, ...) is a no-op.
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
		return setmetatable({
			__kind = kind, __layer = layer, __parent = parent, __shown = true, __text = "", __w = 0, __h = 0,
			__alpha = 1, __texture = nil, __scripts = {},
			__level = (type(parent) == "table" and type(parent.__level) == "number") and (parent.__level + 1) or 1,
		}, Widget)
	end

	local ThemeStub = {
		Paint = function() end,
		CreateText = function(parent) return NewWidget("FontString", nil, parent) end,
		Button = {
			Create = function(parent, opts)
				local b = NewWidget("Button", nil, parent)
				b.__label = type(opts) == "table" and opts.text or opts
				b.__onClick = type(opts) == "table" and opts.onClick or nil
				return b
			end,
		},
		Token = function() return { 0.4, 0.6, 1, 1 } end,
		SetButtonActive = function() end,
		QualityColor = function() return 1, 1, 1 end,
		OnFontsChanged = function() end,
	}

	-- The chart is drawn when an item is set; a house update must never draw it again, so every draw is counted.
	local chartDraws = 0
	-- What the stubbed client and price engine answer the panel (house prices, figures, the open house, whether the chart
	-- has a curve). Each test sets them.
	local answer = {}
	local ChartStub = {
		Create = function(parent)
			local chart = NewWidget("Frame", nil, parent)
			chart.SetData = function() chartDraws = chartDraws + 1 end
			chart.HasHistory = function() return answer.noCurve ~= true end
			return chart
		end,
	}

	-- Replaces the globals and the tables for fn, builds the side panel and passes it to fn. Everything is restored, also
	-- when fn fails.
	local function WithPanel(fn)
		local globals = {
			CreateFrame = function(_, _, parent) return NewWidget("Frame", nil, parent) end,
			C_Timer = { After = function(_, callback) callback() end },
			GetItemIcon = function() return 111 end,
		}
		local fields = {
			{ tbl = Agio, key = "Theme", value = setmetatable(ThemeStub, { __index = Agio.Theme }) },
			{ tbl = Agio.UI, key = "ChartWidget", value = ChartStub },
			{ tbl = Agio.PriceEngine, key = "GetHousePrices", value = function() return answer.prices end },
			{ tbl = Agio.PriceEngine, key = "GetHouseStats", value = function() return answer.stats end },
			{ tbl = Agio.PriceEngine, key = "GetBestTime", value = function() return answer.best end },
			{ tbl = Agio.PriceEngine, key = "GetOwnSalesPerDay", value = function() return answer.own, answer.own and 5 or 0 end },
			{ tbl = Agio.PriceEngine, key = "GetDemand", value = function() return answer.demand, "provider" end },
			{ tbl = Agio.PriceEngine, key = "HasPricebookHistory", value = function() return answer.history == true end },
			{ tbl = Agio.PriceEngine, key = "IsHistoryAllItems", value = function() return false end },
			{ tbl = Agio.Sync, key = "IsPresent", value = function() return true end },
			{ tbl = Agio.Theme.Tooltip, key = "ShowLines", value = function(_, lines) answer.tip = lines end },
			{ tbl = Agio.PriceEngine, key = "GetReference", value = function() return nil end },
			{ tbl = Agio.PriceEngine, key = "GetSeries", value = function() return {} end },
			{ tbl = Agio.PriceEngine, key = "EnsureHistory", value = function() end },
			{ tbl = Agio.AH, key = "GetOpenHouse", value = function() return answer.house end },
		}
		local savedGlobals, savedFields = {}, {}
		for key, value in pairs(globals) do
			savedGlobals[key] = rawget(_G, key)
			_G[key] = value
		end
		for i = 1, #fields do
			savedFields[i] = fields[i].tbl[fields[i].key]
			fields[i].tbl[fields[i].key] = fields[i].value
		end
		local ok, err = pcall(function()
			fn(Agio.UI.SideChartPanel.Create(NewWidget("Frame")))
		end)
		for i = #fields, 1, -1 do
			fields[i].tbl[fields[i].key] = savedFields[i]
		end
		for key in pairs(globals) do
			_G[key] = savedGlobals[key]
		end
		for key in pairs(answer) do
			answer[key] = nil
		end
		if not ok then
			error(err, 0)
		end
	end

	local ITEM = { key = KEY, id = 990301, name = "Prueba de casa", quality = 1, icon = 134400 }
	local EVENT = Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED

	Test("house row: the own house reads now only for a reading under an hour old, and its age otherwise", function()
		WithPanel(function(panel)
			local cells = panel:GetHouseRow()
			answer.prices = { own = "horde", open = "horde", horde = { copper = 4000, ageSec = 600, source = "scan" } }
			panel:SetItem(ITEM)
			AssertEq(cells.horde.age:GetText(), Say("age_now"), "a reading ten minutes old reads now, the own house included")

			answer.prices = { own = "horde", open = "horde", horde = { copper = 4000, ageSec = 3600, source = "scan" } }
			panel:SetItem(ITEM)
			AssertEq(cells.horde.age:GetText(), Say("age_hours", 1), "an hour old is no longer live")

			answer.prices = { own = "horde", open = "horde", horde = { copper = 4000, ageSec = 7200, source = "scan" } }
			panel:SetItem(ITEM)
			AssertEq(cells.horde.age:GetText(), Say("age_hours", 2), "two hours old reads its age")
		end)
	end)

	Test("house row: the own house's reference (whole days, no seconds) shows its age, never now", function()
		WithPanel(function(panel)
			local cells = panel:GetHouseRow()
			answer.prices = { own = "horde", open = "horde", horde = { copper = 4000, ageDays = 0, source = "history" } }
			panel:SetItem(ITEM)
			AssertEq(cells.horde.age:GetText(), Say("age_under_day"), "a reference of today reads under a day, not now")

			answer.prices = { own = "horde", open = "horde", horde = { copper = 4000, ageDays = 2, source = "history" } }
			panel:SetItem(ITEM)
			AssertEq(cells.horde.age:GetText(), Say("age_days", 2), "a reference two days old reads its days")

			answer.prices = { own = "horde", horde = { copper = 4000, ageDays = 2, source = "history" } }
			panel:SetItem(ITEM)
			AssertEq(cells.horde.age:GetText(), Say("age_days", 2), "with the Auction House closed the rule is the same")
		end)
	end)

	Test("house row: a house update for the item shown re-reads the row, another item's update does not, the chart stays", function()
		WithPanel(function(panel)
			local cells = panel:GetHouseRow()
			local prices = { own = "horde", open = "horde", horde = { copper = 4000, ageSec = 600, source = "scan" } }
			answer.prices = prices
			panel:SetItem(ITEM)
			local draws = chartDraws
			AssertEq(cells.horde.value:GetText(), Agio.Money.FormatCompact(4000), "the first value")

			prices.horde.copper = 5000
			Agio.Events.Emit(EVENT, { house = "horde", keys = { KEY }, source = "search", at = 0 })
			AssertEq(cells.horde.value:GetText(), Agio.Money.FormatCompact(5000), "a key of the item re-reads the row")

			prices.horde.copper = 6000
			Agio.Events.Emit(EVENT, { house = "horde", keys = { "i:111" }, source = "browse", at = 0 })
			AssertEq(cells.horde.value:GetText(), Agio.Money.FormatCompact(5000), "another item's key does not")

			prices.horde.copper = 6500
			Agio.Events.Emit(EVENT, { house = "horde", keys = nil, source = "fullscan", at = 0 })
			AssertEq(cells.horde.value:GetText(), Agio.Money.FormatCompact(6500), "keys nil (every item) re-reads the row")

			AssertEq(chartDraws, draws, "a house update never draws the chart again")
		end)
	end)

	-- #266: the panel is item, period, chart, marks, a block of rows and the house prices.
	local Money = Agio.Money
	local OWN = { own = "horde", open = "horde", horde = { copper = 4000, ageSec = 600, source = "scan" } }
	local BEST = {
		hasDays = true, buyDay = 3, buyDayPct = -8, sellDay = 1, sellDayPct = 6,
		hasHours = true, buyBucket = 1, buyBucketPct = -5,
	}

	-- The ids of the rows that show, in draw order.
	local function Shown(panel)
		local rows, ids = panel:GetRows(), {}
		for _, id in ipairs({ "lowest", "usual", "sales", "breakeven", "cheapest" }) do
			if rows[id].shown then
				ids[#ids + 1] = id
			end
		end
		return table.concat(ids, ",")
	end

	local function RowText(panel, id)
		local row = panel:GetRows()[id]
		return row.value:GetText() .. row.extra:GetText()
	end

	local function WithOwnReference(fn)
		WithFields(Agio.PriceEngine, { GetReference = function() return 4000 end }, fn)
	end

	Test("side panel rows: with every figure, four rows in order and no current minimum", function()
		WithPanel(function(panel)
			answer.prices, answer.best, answer.own = OWN, BEST, 4.2
			answer.stats = { lowest = 3000, typical = 11500, salesPerDay = 198, longTerm = 12000, recent = 11000, listings = 9 }
			-- The break-even reads the reference, which the harness answers with nil: this case sets it.
			Agio.PriceEngine.GetReference = function() return 4000 end
			panel:SetItem(ITEM)
			AssertEq(Shown(panel), "usual,sales,breakeven,cheapest", "the four rows")
			AssertEq(RowText(panel, "usual"), Money.FormatCompact(11500), "the 14-day median")
			AssertEq(RowText(panel, "sales"), "198" .. Say("own_sales_after", "4" .. Say("decimal_mark") .. "2"),
				"the market's sales and the player's own")
			AssertEq(RowText(panel, "breakeven"), Money.FormatCompact(Money.BreakEven(4000, Money.CutPctFor("horde"))),
				"break-even at the house's cut")
			AssertEq(RowText(panel, "cheapest"), Say("wday_3") .. ", " .. Say("best_time_hours", 6, 12),
				"the cheapest weekday and hours")
		end)
	end)

	Test("side panel rows: a row without data is not shown, and with none there is no block", function()
		WithPanel(function(panel)
			answer.prices = OWN
			panel:SetItem(ITEM)
			AssertEq(Shown(panel), "", "no row without data")
			AssertEq(panel:GetModeState().stats, false, "and no block")
			answer.own = 0.5
			panel:Refresh()
			AssertEq(Shown(panel), "sales", "only the player's own sales")
			AssertEq(RowText(panel, "sales"), Say("own_sales", "0" .. Say("decimal_mark") .. "5"), "without a separator")
			answer.own, answer.demand = nil, 37
			panel:Refresh()
			AssertEq(RowText(panel, "sales"), "37", "the own house falls back to the provider's sales")
		end)
	end)

	Test("side panel rows: cheapest shows the weekday or the hours alone, and its tooltip the percentages", function()
		WithPanel(function(panel)
			answer.prices = OWN
			answer.best = { hasDays = true, buyDay = 3, buyDayPct = -8, sellDay = 1, sellDayPct = 6 }
			panel:SetItem(ITEM)
			AssertEq(RowText(panel, "cheapest"), Say("wday_3"), "the weekday alone")
			answer.best = { hasHours = true, buyBucket = 2, buyBucketPct = -4 }
			panel:Refresh()
			AssertEq(RowText(panel, "cheapest"), Say("best_time_hours", 12, 18), "the hours alone")
			answer.best = BEST
			panel:Refresh()
			local row = panel:GetRows().cheapest.frame
			row.__scripts.OnEnter(row)
			AssertEq(table.concat(answer.tip, "|"), table.concat({
				Say("stat_cheapest"),
				Say("cheapest_tip_day", Say("wday_3"), -8),
				Say("cheapest_tip_hours", Say("best_time_hours", 6, 12), -5),
				Say("cheapest_tip_sell", Say("wday_1"), 6),
			}, "|"), "the percentages and the best day to sell")
		end)
	end)

	Test("side panel rows: Ver subasta adds the current minimum first", function()
		WithPanel(function(panel)
			answer.prices, answer.stats = OWN, { lowest = 3000, typical = 11500 }
			panel:SetItem(ITEM)
			AssertEq(Shown(panel), "usual", "no minimum beside the offers table")
			panel:SetBrowseLayout(true)
			AssertEq(Shown(panel), "lowest,usual", "the minimum is the first row")
			AssertEq(RowText(panel, "lowest"), Money.FormatCompact(3000), "the house's lowest")
			-- `price` is the whole lot: the cheapest unit is in the second, dearer lot.
			local listed = {}
			for k, v in pairs(ITEM) do
				listed[k] = v
			end
			listed.offers = { { unitPrice = 5000, price = 5000 }, { unitPrice = 2000, price = 40000 } }
			panel:SetItem(listed)
			AssertEq(RowText(panel, "lowest"), Money.FormatCompact(2000), "the cheapest unit of the listed offers")
		end)
	end)

	Test("side panel rows: the neutral house has its own figures and no chart, cheapest or history request", function()
		WithPanel(function(panel)
			answer.house, answer.best, answer.demand = "neutral", BEST, 37
			answer.prices = { own = "horde", open = "neutral" }
			answer.stats = { typical = 9000 }
			WithOwnReference(function() end)
			panel:SetItem(ITEM)
			AssertEq(Shown(panel), "usual", "the own house's demand and best time are not the neutral house's")
			AssertEq(panel:GetModeState().chart, false, "no chart: there is no neutral history")
			local requestRow = panel:GetRequestControls()
			AssertEq(requestRow:IsShown(), false, "no request without a chart")
			answer.stats = { typical = 9100 }
			Agio.Events.Emit(EVENT, { house = "neutral", keys = { KEY }, source = "search", at = 0 })
			AssertEq(RowText(panel, "usual"), Money.FormatCompact(9100), "a neutral update re-reads the rows")
		end)
	end)

	Test("side panel: the history request shows only for an item without a history of its own", function()
		WithPanel(function(panel)
			answer.prices, answer.history = OWN, true
			panel:SetItem(ITEM)
			local requestRow = panel:GetRequestControls()
			AssertEq(requestRow:IsShown(), false, "the item has its history")
			answer.history = false
			panel:Refresh()
			AssertEq(requestRow:IsShown(), true, "no history of its own")
		end)
	end)

	Test("side panel marks: the tooltip names the series, says what it is and that a click toggles it", function()
		WithPanel(function(panel)
			answer.prices = OWN
			panel:SetItem(ITEM)
			local wanted = {
				{ "chart_min", "mark_min_tip" }, { "chart_market", "mark_market_tip" }, { "chart_long_term", "mark_history_tip" },
			}
			local marks = panel:GetMarks()
			AssertEq(#marks, 3, "three marks")
			for i = 1, #marks do
				local btn = marks[i].btn
				btn.__scripts.OnEnter(btn)
				AssertEq(answer.tip[1], Agio.Strings.T("core", wanted[i][1]), "the name of the series")
				AssertEq(answer.tip[2], Say(wanted[i][2]), "what it is")
				AssertEq(answer.tip[3].text, Say("mark_click_tip"), "what a click does")
				AssertEq(answer.tip[3].muted, true, "muted")
				AssertEq(btn:GetHeight(), 22, "the whole entry height is clickable")
				btn.__scripts.OnClick(btn)
				AssertEq(btn:GetAlpha(), 0.35, "a hidden series stays dimmed")
			end
		end)
	end)

	Test("side panel rows: a label and value wider than the row take two lines", function()
		WithPanel(function(panel)
			answer.prices, answer.own = OWN, 4.2
			panel:SetItem(ITEM)
			local row = panel:GetRows().sales
			panel:SetWidth(280)
			panel:Refresh()
			AssertEq(row.stacked, false, "one line when it fits")
			local oneLine = row.height
			row.label.GetStringWidth = function() return 200 end
			row.extra.GetStringWidth = function() return 100 end
			row.value.GetStringWidth = function() return 0 end
			panel:Refresh()
			row.label.GetStringWidth, row.extra.GetStringWidth, row.value.GetStringWidth = nil, nil, nil
			AssertEq(row.stacked, true, "two lines when it does not")
			AssertTrue(row.height > oneLine, "and the row is taller")
		end)
	end)

	Test("side panel marks: hidden while the chart has no history to draw, shown once it does", function()
		WithPanel(function(panel)
			local marks = panel.tourParts.legend
			answer.prices, answer.noCurve = OWN, true
			panel:SetItem(ITEM)
			AssertEq(marks:IsShown(), false, "nothing to show or hide")
			AssertEq(panel:GetModeState().legend, false, "and the state says so")
			answer.noCurve = false
			panel:Refresh()
			AssertEq(marks:IsShown(), true, "with history they show")
		end)
	end)

	-- Gives the price of every card a natural width no card of the panel can hold.
	local function WidenPrices(panel, width)
		local cells = panel:GetHouseRow()
		for _, house in ipairs({ "horde", "alliance", "neutral" }) do
			cells[house].value.GetStringWidth = function() return width end
		end
	end

	local THREE = {
		own = "horde", open = "horde",
		horde = { copper = 4000, ageSec = 7200, source = "scan" },
		alliance = { copper = 5000, ageSec = 7200, source = "scan" },
		neutral = { copper = 6000, ageSec = 7200, source = "scan" },
	}

	Test("side panel houses: three cards while every price fits, compact rows with the whole price when one does not", function()
		WithPanel(function(panel)
			answer.prices = THREE
			panel:SetWidth(280)
			panel:SetItem(ITEM)
			local cells = panel:GetHouseRow()
			AssertEq(panel:GetHouseList(), nil, "cards at a width that holds the prices")
			WidenPrices(panel, 120)
			panel:Refresh()
			local list = panel:GetHouseList()
			AssertTrue(list ~= nil, "compact rows")
			for _, house in ipairs({ "horde", "alliance", "neutral" }) do
				local row = list.rows[house]
				AssertEq(cells[house].frame:IsShown(), false, "no card behind the rows")
				AssertEq(row.value:GetText(), cells[house].value:GetText(), "the same price")
				AssertEq(row.age:IsShown(), true, "the age fits on the row")
				AssertEq(row.ageInTip, false, "so no tooltip is needed")
			end
			WidenPrices(panel, 0)
			panel:Refresh()
			AssertEq(panel:GetHouseList(), nil, "the cards come back")
			AssertEq(cells.horde.frame:IsShown(), true, "shown")
		end)
	end)

	Test("side panel houses: compact rows show every age, or none does and each stays in its tooltip", function()
		WithPanel(function(panel)
			answer.prices = THREE
			panel:SetWidth(280)
			panel:SetItem(ITEM)
			WidenPrices(panel, 120)
			panel:Refresh()
			local row = panel:GetHouseList().rows.horde
			row.frame.__scripts.OnEnter(row.frame)
			AssertEq(answer.tip, nil, "the age is on the row")
			row.age.GetStringWidth = function() return 400 end
			panel:Refresh()
			AssertEq(row.age:IsShown(), false, "no room on the row")
			-- One rule for the block: the rows whose age would fit hide it too.
			local rows = panel:GetHouseList().rows
			for _, house in ipairs({ "alliance", "neutral" }) do
				AssertEq(rows[house].age:IsShown(), false, house .. ": no age while another row has no room")
				answer.tip = nil
				rows[house].frame.__scripts.OnEnter(rows[house].frame)
				AssertEq(answer.tip[3].text, Say("age_hours", 2), house .. ": its age is in the tooltip")
			end
			row.frame.__scripts.OnEnter(row.frame)
			AssertEq(answer.tip[1], Say("house_horde"), "the house")
			AssertEq(answer.tip[2], Money.FormatCompact(4000), "its price")
			AssertEq(answer.tip[3].text, Say("age_hours", 2), "its age")
			-- A price wider than the whole row beside the name takes a second line.
			AssertEq(row.stacked, false, "one line while the price fits")
			row.value.GetStringWidth = function() return 400 end
			panel:Refresh()
			AssertEq(row.stacked, true, "two lines, never cut")
		end)
	end)

	Test("side panel period: the picker goes under its label when both do not fit", function()
		WithPanel(function(panel)
			answer.prices = OWN
			panel:SetWidth(280)
			panel:SetItem(ITEM)
			local bar, picker = panel.tourParts.range, panel:GetRangePicker()
			AssertTrue(picker ~= nil, "the picker exists")
			local oneLine = bar:GetHeight()
			picker.GetWidth = function() return 400 end
			panel:Refresh()
			AssertTrue(bar:GetHeight() > oneLine, "two lines")
		end)
	end)
end
