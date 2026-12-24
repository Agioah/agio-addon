-- Offline tests for the pure helpers of the Auction House side panel's house row (Agio_AH/UI/SideChartPanel.lua):
-- the age line from ageSec (and its whole-day fallback), the live "now", the neutral mode decision and the neutral figures
-- (the net is taken from PriceEngine.GetHouseReference, never from the stats fields). The widget checks run in scripts/ui_smoke.lua.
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

	Test("neutral mode: only the open neutral house switches the panel to the stats block", function()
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

	Test("neutral figures: the net is taken from the reference price, the break-even from the own house's reference", function()
		local PE = Agio.PriceEngine
		local Money = Agio.Money
		local pct = Money.CutPctFor("neutral")
		WithFields(PE, {
			-- The stats carry other fields: the net must not read them.
			GetHouseStats = function() return { lowest = 1, typical = 1, longTerm = 2, asOfDay = 20000 } end,
			GetHouseReference = function(key, house)
				AssertEq(house, "neutral", "the reference is asked for the neutral house")
				return 10000
			end,
			GetReference = function(key)
				AssertEq(key, KEY, "the own reference is asked for the item")
				return 4000
			end,
			-- The own house's latest reading is 9000: the break-even must not read it (it reads the reference).
			GetHousePrices = function()
				return { own = "horde", open = "neutral", horde = { copper = 9000, ageSec = 600, source = "scan" } }
			end,
		}, function()
			local f = SideChart.NeutralFigures(KEY)
			AssertEq(f.pct, pct, "the neutral cut")
			AssertEq(f.net, Money.NetAfterCut(10000, pct), "net of the reference price after the neutral cut")
			AssertEq(f.breakEven, Money.BreakEven(4000, pct), "break-even of the own house's reference (GetReference)")
			AssertEq(f.stats.longTerm, 2, "the stats are passed on for the market figures")
		end)
	end)

	Test("neutral figures: no reference and no own price read as nothing, never as an invented value", function()
		local PE = Agio.PriceEngine
		WithFields(PE, {
			GetHouseStats = function() return nil end,
			GetHouseReference = function() return nil end,
			GetReference = function() return nil end,
			GetHousePrices = function() return { own = "horde", open = nil, horde = nil } end,
		}, function()
			local f = SideChart.NeutralFigures(KEY)
			AssertEq(f.stats, nil, "no stats")
			AssertEq(f.net, nil, "no net without a reference")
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
	local ChartStub = {
		Create = function(parent)
			local chart = NewWidget("Frame", nil, parent)
			chart.SetData = function() chartDraws = chartDraws + 1 end
			return chart
		end,
	}

	-- What the stubbed client and price engine answer the panel: the house prices of the item, its neutral stats and the
	-- open house ("faction" | "neutral" | nil). Each test sets them.
	local answer = {}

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
			{ tbl = Agio.PriceEngine, key = "GetHouseReference", value = function() return nil end },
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
		answer.house, answer.prices, answer.stats = nil, nil, nil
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

	Test("house row: the listed offers give the minimum per unit and the count of the stats", function()
		WithPanel(function(panel)
			local statRows = panel:GetStatsBlock()
			answer.house = "neutral"
			answer.prices = { own = "horde", open = "neutral", neutral = { copper = 5555, ageSec = 60, source = "scan" } }
			answer.stats = { lowest = 5555, listings = 3 }
			local listed = {}
			for k, v in pairs(ITEM) do
				listed[k] = v
			end
			-- `price` is the whole lot: the cheapest unit is in the second, dearer lot.
			listed.offers = { { unitPrice = 5000, price = 5000 }, { unitPrice = 4000, price = 40000 } }
			panel:SetItem(listed)
			AssertEq(statRows[1].value:GetText(), Agio.Money.FormatCompact(4000), "the cheapest unit")
			AssertEq(statRows[6].value:GetText(), "2", "the offers listed")
			listed.offers = {}
			panel:Refresh()
			AssertEq(statRows[1].value:GetText(), Agio.Money.FormatCompact(5555), "no offers: the stored minimum")
			AssertEq(statRows[6].value:GetText(), "3", "no offers: the stored count")
		end)
	end)

	Test("house row: in the neutral mode a neutral update re-reads the stats, a faction house update does not", function()
		WithPanel(function(panel)
			local statRows = panel:GetStatsBlock()
			answer.house = "neutral"
			answer.prices = { own = "horde", open = "neutral", neutral = { copper = 5555, ageSec = 60, source = "scan" } }
			answer.stats = { lowest = 5555, listings = 3 }
			panel:SetItem(ITEM)
			AssertEq(statRows[1].value:GetText(), Agio.Money.FormatCompact(5555), "the first stats value")

			answer.stats = { lowest = 6666, listings = 3 }
			Agio.Events.Emit(EVENT, { house = "horde", keys = nil, source = "fullscan", at = 0 })
			AssertEq(statRows[1].value:GetText(), Agio.Money.FormatCompact(5555), "a faction house update leaves the stats")

			Agio.Events.Emit(EVENT, { house = "neutral", keys = { KEY }, source = "search", at = 0 })
			AssertEq(statRows[1].value:GetText(), Agio.Money.FormatCompact(6666), "a neutral update re-reads the stats")
		end)
	end)
end
