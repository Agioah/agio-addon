-- Offline tests for the price widgets (Phase B1): every widget reads prices only through Agio.PriceEngine, shows only
-- real data and labels the reference honestly. Covers the source guard (no direct History365, MarketProvider price,
-- VendorItems or GetItemInfo price reads in the non-core modules), the chart empty state with 0 or 1 real points,
-- the reference tag and its labels, the tooltip and column labels when the reference is the minimum buyout, and the
-- dashboard inventory value, which ignores the NPC sell price.
-- Loaded by tests/run.lua before the sandbox seals os and io (the guard lists files with git and reads them):
--   assert(loadfile("../tests/price_widgets.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local PE = Agio.PriceEngine
local H = Agio.History365
assert(PE and H, "price_widgets: Agio/Core/PriceEngine.lua and History365.lua must load first")

local ioOpen, ioPopen = io.open, io.popen -- kept here: the sandbox removes io after the files load

-- Loads the widget modules this file exercises (run.lua loads only some of them).
assert(loadfile("Agio/UI/ChartWidget.lua"))()
assert(loadfile("Agio/UI/DashboardFrame.lua"))()
local ChartWidget = Agio.UI.ChartWidget
local Dashboard = Agio.UI.DashboardFrame
local Tooltip = Agio.MODULES.ItemTooltip
local OfferColumns = Agio.MODULES.OfferColumns
assert(ChartWidget and Dashboard and Tooltip and OfferColumns, "price_widgets: the widget modules must be loaded")

local TODAY = 21000

local function Fresh()
	_G.AgioHistoryStore = nil
	H.ResetLRU()
end

-- Runs fn with no provider prices, so only local records are real, then restores them. The adapter itself stays (the
-- stock line still reads its owned totals); only its price reads are silenced.
local function WithoutProvider(fn)
	local adapter = Agio.MarketProvider
	local getPrices, getStats = adapter and adapter.GetItemPrices, adapter and adapter.GetStats
	if adapter then
		adapter.GetItemPrices = function() return nil end
		adapter.GetStats = function() return nil end
	end
	local ok, err = pcall(fn)
	if adapter then
		adapter.GetItemPrices, adapter.GetStats = getPrices, getStats
	end
	if not ok then
		error(err, 0)
	end
end

-- ---------------------------------------------------------------------------
-- 1. Source guard
-- ---------------------------------------------------------------------------
-- Non-core modules that show prices. Core (Agio/Core, Data, Adapters) is where the engine lives.
local SCANNED = { "Agio_AH/*.lua", "Agio_Mail/*.lua",
	"Agio_Tooltips/*.lua", "Agio_Professions/*.lua", "Agio/UI/*.lua" }

-- Allowed names: History365.GetMeta reads a name and an icon (not a price). The price-side writes (RecordLiveMin,
-- RecordSnapshot and the other Record* and Save* functions) store data and are not reads,
-- so they stay where they are. No provider call is allowed in a widget: owned stock is read through Agio.Inventory only
-- (tests/inventory_contract.lua, test 12).
local ALLOWED_HISTORY = { GetMeta = true }
local ALLOWED_PROVIDER = {}

-- Returns why a line reads a price directly, or nil. Comments are stripped first.
local function ForbiddenReason(line)
	local code = line:gsub("%-%-.*$", "")
	for name in code:gmatch("History365%.([%w_]+)") do
		if name:match("^Get") and not ALLOWED_HISTORY[name] then
			return "History365." .. name .. " (prices come from Agio.PriceEngine)"
		end
	end
	for name in code:gmatch("MarketProvider%.([%w_]+)") do
		if not ALLOWED_PROVIDER[name] then
			return "MarketProvider." .. name .. " (prices come from Agio.PriceEngine)"
		end
	end
	if code:find("VendorItems", 1, true) then
		return "VendorItems (NPC prices come from Agio.PriceEngine.GetVendorInfo)"
	end
	if code:find("GetVendorPrices", 1, true) then
		return "History365.GetVendorPrices (use Agio.PriceEngine.GetVendorInfo)"
	end
	if code:find("select%s*%(%s*11%s*,") then
		return "select(11, ...) is the sell price of GetItemInfo (use Agio.PriceEngine)"
	end
	local lower = code:lower()
	if code:find("GetItemInfo", 1, true) and (lower:find("sell", 1, true) or lower:find("vendor", 1, true)) then
		return "GetItemInfo used for a vendor price (use Agio.PriceEngine)"
	end
	if code:find("typical%s+or%s+[%w_%.%[%]]*lowest") then
		return "typical falls back to lowest (use Agio.PriceEngine.GetReference and its tag)"
	end
	if code:find("lowest%s+or%s+[%w_%.%[%]]*typical") then
		return "lowest falls back to typical (use Agio.PriceEngine.GetReference and its tag)"
	end
	return nil
end

Test("Source guard: the matcher flags direct price reads and passes the allowed ones", function()
	local bad = {
		"local v = Agio.History365.GetSeries(k, '30D')",
		"local p = Agio.MarketProvider.GetItemPrices(k)",
		"local n = VendorItems.GetBuyPrice(id)",
		"local s = select(11, GetItemInfo(id))",
		"local x = Agio.History365.GetVendorPrices(k)",
		"local m = pe.typical or pe.lowest or 0",
		"local m = p.lowest or currentItem.typical",
		"local d = Agio.History365.GetDemand(k)",
		"local g = Agio.MarketProvider.GetOwnedTotals(k)",
	}
	for i = 1, #bad do
		AssertTrue(ForbiddenReason(bad[i]) ~= nil, "must flag: " .. bad[i])
	end
	local good = {
		"local m, age, tag = Agio.PriceEngine.GetReference(k)",
		"local v = Agio.History365.GetMeta(k)",
		"local name = C_Item.GetItemInfo(id)",
		"local t = Agio.History365.FormatDemandDaily(d)",
		"Agio.History365.RecordLiveMin(selectedItem.key, offers[1].price, name, quality, icon)",
		"-- Agio.History365.GetSeries was removed from this widget",
		"local lo = p.lowest",
	}
	for i = 1, #good do
		AssertEq(ForbiddenReason(good[i]), nil, "must allow: " .. good[i])
	end
end)

Test("Source guard: no widget reads prices outside Agio.PriceEngine", function()
	local files = {}
	for _, pattern in ipairs(SCANNED) do
		local pipe = assert(ioPopen('git ls-files --cached --others --exclude-standard -- "' .. pattern .. '" 2>&1'),
			"price guard needs git")
		for line in pipe:lines() do
			local path = line:gsub("\r$", "")
			-- git still lists a tracked file that was deleted from the working tree until the deletion is committed.
			local probe = io.open(path, "r")
			if probe then
				probe:close()
				files[#files + 1] = path
			end
		end
		pipe:close()
	end
	table.sort(files)
	AssertTrue(#files >= 30, "the guard scans the widget modules (" .. #files .. " files)")
	local offenders = {}
	for _, path in ipairs(files) do
		local fh = assert(ioOpen(path, "r"), "cannot open " .. path)
		local lineNo = 0
		for line in fh:lines() do
			lineNo = lineNo + 1
			local why = ForbiddenReason(line)
			if why then
				offenders[#offenders + 1] = path .. ":" .. lineNo .. " " .. why
			end
		end
		fh:close()
	end
	AssertEq(#offenders, 0, "direct price reads: " .. table.concat(offenders, "; "))
end)

-- ---------------------------------------------------------------------------
-- 2. Chart series: real points only
-- ---------------------------------------------------------------------------
Test("Series: an item with no real record has no points (no invented baseline)", function()
	Fresh()
	WithoutProvider(function()
		AssertEq(#H.GetSeries("i:880001", "30D", TODAY), 0, "History365 has no point")
		AssertEq(#PE.GetSeries("i:880001", "30D", TODAY), 0, "PriceEngine has no point")
	end)
end)

Test("Series: one real day gives one point, never a duplicated 'now' point", function()
	Fresh()
	WithoutProvider(function()
		H.RecordSnapshot("i:880002", 5000, 6000, 5500, TODAY - 2)
		local s = PE.GetSeries("i:880002", "30D", TODAY)
		AssertEq(#s, 1, "one real day is one point")
		AssertEq(s[1].lowest, 5000, "its minimum buyout")
		AssertEq(s[1].typical, 6000, "its market value")
		AssertEq(s[1].label, "-2d", "its age label")
	end)
end)

Test("Series: each field keeps its own value, never copied from another field", function()
	Fresh()
	WithoutProvider(function()
		H.RecordSnapshot("i:880003", 4000, nil, nil, TODAY - 3)
		H.RecordSnapshot("i:880003", 4100, 4500, nil, TODAY - 1)
		local s = PE.GetSeries("i:880003", "30D", TODAY)
		AssertEq(#s, 2, "two real days")
		AssertEq(s[1].lowest, 4000, "first day minimum")
		AssertEq(s[1].typical, nil, "a day without a market value has no market (not the minimum)")
		AssertEq(s[1].longTerm, nil, "and no longTerm value")
		AssertEq(s[2].typical, 4500, "second day market")
		AssertEq(s[2].lowest, 4100, "second day minimum")
	end)
end)

-- ---------------------------------------------------------------------------
-- 3. Chart widget: the empty state with 0 or 1 real point
-- ---------------------------------------------------------------------------
-- A WoW frame stand-in: capitalised methods are no-ops, and the few getters and text/visibility calls are recorded.
local function NewWidget(kind)
	local w = { __kind = kind, __shown = true, __text = "", __w = 400, __h = 200 }
	return setmetatable(w, {
		__index = function(_, k)
			if k == "GetWidth" then return function(self) return self.__w end end
			if k == "GetHeight" then return function(self) return self.__h end end
			if k == "GetFrameLevel" then return function() return 1 end end
			if k == "SetText" then return function(self, s) self.__text = s end end
			if k == "GetText" then return function(self) return self.__text end end
			if k == "SetShown" then return function(self, v) self.__shown = (v ~= false and v ~= nil) end end
			if k == "Show" then return function(self) self.__shown = true end end
			if k == "Hide" then return function(self) self.__shown = false end end
			if k == "IsShown" then return function(self) return self.__shown end end
			if k == "IsMouseOver" then return function() return false end end
			if k == "CreateTexture" or k == "CreateMaskTexture" or k == "CreateLine" or k == "CreateFontString" then
				return function() return NewWidget(k) end
			end
			if type(k) == "string" and k:match("^%u") then
				return function() end
			end
			return nil
		end,
	})
end

-- Builds a chart with a stand-in theme and client frames; returns the chart and its empty-state label.
local function BuildChart()
	local emptyText = Agio.Strings.T("core", "chart_empty")
	local texts = {}
	local fakeTheme = {
		Paint = function() end,
		CreateText = function()
			local fs = NewWidget("FontString")
			texts[#texts + 1] = fs
			return fs
		end,
		Token = function(name)
			if name == "good" then return { 0, 1, 0, 1 } end
			return { 1, 1, 1, 1 }
		end,
		OnChange = function() end,
	}
	local savedTheme, savedCreate = Agio.Theme, _G.CreateFrame
	Agio.Theme = setmetatable(fakeTheme, { __index = savedTheme })
	_G.CreateFrame = function() return NewWidget("Frame") end
	local ok, chart = pcall(ChartWidget.Create, NewWidget("Frame"))
	Agio.Theme, _G.CreateFrame = savedTheme, savedCreate
	if not ok then
		error(chart, 0)
	end
	local emptyLbl = nil
	for i = 1, #texts do
		if texts[i].__text == emptyText then
			emptyLbl = texts[i]
		end
	end
	AssertTrue(emptyLbl ~= nil, "the chart owns the empty-state label")
	return chart, emptyLbl, emptyText
end

Test("Chart: with 0 or 1 real point it shows the empty state, never a line", function()
	local chart, emptyLbl, emptyText = BuildChart()
	AssertEq(emptyLbl:GetText(), emptyText, "the empty state text is the registered one")

	chart:SetData({})
	AssertEq(emptyLbl:IsShown(), true, "0 points: empty state")

	chart:SetData({ { label = "-2d", lowest = 5000, typical = 6000, longTerm = 5500 } })
	AssertEq(emptyLbl:IsShown(), true, "1 real point: still the empty state, no duplicated point")

	chart:SetData({
		{ label = "-2d", lowest = 5000, typical = 6000, longTerm = 5500 },
		{ label = "-1d", lowest = 5100, typical = 6100, longTerm = 5600 },
	})
	AssertEq(emptyLbl:IsShown(), false, "2 real points: the chart draws and the empty state is hidden")
end)

Test("Chart: a gold curve with one movement shows its marker, and the price charts still need two points", function()
	local chart, emptyLbl = BuildChart()
	chart:SetData({ { label = "10:00", account = 90000 } }, 1)
	AssertEq(emptyLbl:IsShown(), false, "one gold movement of today: the chart shows it, not the empty state")
	chart:SetData({ { label = "10:00", account = 90000 } })
	AssertEq(emptyLbl:IsShown(), true, "without minPoints 1 a single point is the empty state")
end)

-- ---------------------------------------------------------------------------
-- 3b. Chart x-axis (7D days) and tooltip: the axis reads axisLabel, the tooltip reads label
-- ---------------------------------------------------------------------------
-- A driven stand-in: the frame keeps the scripts it is given, so OnUpdate (the hover) can be called by the test.
local function DrivenWidget(kind)
	local w = NewWidget(kind)
	w.__scripts = {}
	w.SetScript = function(self, name, fn) self.__scripts[name] = fn end
	return w
end

-- Builds a chart with a 400 x 200 frame, a plot that accepts the mouse at x = 0 and records every anchor, so the axis
-- FontStrings (anchored to the plot) and the tooltip title (anchored to the tip at 6, -5) can be told apart.
local function BuildAxisChart()
	local texts, plot = {}, nil
	local fakeTheme = {
		Paint = function() end,
		CreateText = function()
			local fs = DrivenWidget("FontString")
			fs.SetPoint = function(self, ...) self.__anchor = { ... } end
			texts[#texts + 1] = fs
			return fs
		end,
		Token = function(name)
			if name == "good" then return { 0, 1, 0, 1 } end
			return { 1, 1, 1, 1 }
		end,
		OnChange = function() end,
	}
	local savedTheme, savedCreate = Agio.Theme, _G.CreateFrame
	Agio.Theme = setmetatable(fakeTheme, { __index = savedTheme })
	local createdFrames = 0
	_G.CreateFrame = function()
		local f = DrivenWidget("Frame")
		createdFrames = createdFrames + 1
		if createdFrames == 2 then
			plot = f
			f.__isPlot = true
			f.IsMouseOver = function() return true end
			f.GetLeft = function() return 0 end
			f.GetEffectiveScale = function() return 1 end
		end
		return f
	end
	local ok, chart = pcall(ChartWidget.Create, DrivenWidget("Frame"))
	Agio.Theme, _G.CreateFrame = savedTheme, savedCreate
	if not ok then
		error(chart, 0)
	end
	return chart, texts
end

-- The three x-axis texts by slot: start (TOPLEFT on the plot), mid (TOP on the plot), finish (TOPRIGHT on the plot).
local AXIS_SLOT = { TOPLEFT = "start", TOP = "mid", TOPRIGHT = "finish" }
local function AxisTexts(texts)
	local out = {}
	for _, fs in ipairs(texts) do
		local a = fs.__anchor
		if a and type(a[2]) == "table" and a[2].__isPlot and AXIS_SLOT[a[1]] then
			out[AXIS_SLOT[a[1]]] = fs.__text
		end
	end
	return out
end

-- The tooltip title: the text anchored at (6, -5) inside the tip (TOPLEFT of the tip, the readout's first line).
local function TooltipTitle(texts)
	for _, fs in ipairs(texts) do
		local a = fs.__anchor
		if a and a[1] == "TOPLEFT" and type(a[2]) == "table" and not a[2].__isPlot and a[4] == 6 and a[5] == -5 then
			return fs.__text
		end
	end
	return nil
end

-- Moves the cursor to cx (the plot is 400 px wide, starting at x = 0) and runs the hover handler.
local function HoverAt(chart, cx)
	local previous = _G.GetCursorPosition
	_G.GetCursorPosition = function() return cx end
	local ok, err = pcall(chart.__scripts.OnUpdate)
	_G.GetCursorPosition = previous
	if not ok then
		error(err, 0)
	end
end

Test("Chart axis: 7D points read axisLabel on the x-axis and label in the tooltip", function()
	local chart, texts = BuildAxisChart()
	chart:SetData({
		{ label = "d-2 10h", axisLabel = "-2d", lowest = 5000, typical = 6000, longTerm = 5500 },
		{ label = "d-1 12h", axisLabel = "-1d", lowest = 5100, typical = 6100, longTerm = 5600 },
		{ label = "14:00", axisLabel = "Hoy", lowest = 5200, typical = 6200, longTerm = 5700 },
	})
	local axis = AxisTexts(texts)
	AssertEq(axis.start, "-2d", "the start label is the axisLabel of the first day")
	AssertEq(axis.mid, "-1d", "the middle label is the axisLabel of the middle point")
	AssertEq(axis.finish, "Hoy", "the end label is Hoy")

	HoverAt(chart, 0)
	AssertEq(TooltipTitle(texts), "d-2 10h", "the tooltip keeps the label (the exact hour)")
	HoverAt(chart, 400)
	AssertEq(TooltipTitle(texts), "14:00", "the tooltip of the newest point keeps its hour")
	axis = AxisTexts(texts)
	AssertEq(axis.start, "-2d", "hovering does not change the axis")
	AssertEq(axis.finish, "Hoy", "hovering does not change the end label")
end)

Test("Chart axis: points without axisLabel (1D, 30D) keep reading label on the x-axis", function()
	local chart, texts = BuildAxisChart()
	chart:SetData({
		{ label = "10:00", lowest = 5000 },
		{ label = "11:00", lowest = 5100 },
		{ label = "12:00", lowest = 5200 },
	})
	local axis = AxisTexts(texts)
	AssertEq(axis.start, "10:00", "the start label falls back to label")
	AssertEq(axis.mid, "11:00", "the middle label falls back to label")
	AssertEq(axis.finish, "12:00", "the end label falls back to label")
	HoverAt(chart, 200)
	AssertEq(TooltipTitle(texts), "11:00", "the tooltip reads label")
end)

Test("Chart axis: the middle label is written only with 3 or more points", function()
	local chart, texts = BuildAxisChart()
	chart:SetData({
		{ label = "d-1 09h", axisLabel = "-1d", lowest = 5000 },
		{ label = "15:00", axisLabel = "Hoy", lowest = 5100 },
	})
	local axis = AxisTexts(texts)
	AssertEq(axis.start, "-1d", "two points: the start label is written")
	AssertEq(axis.finish, "Hoy", "two points: the end label is written")
	AssertEq(axis.mid, "", "two points: no middle label")
end)

-- ---------------------------------------------------------------------------
-- 4. Reference: the tag and its honest labels
-- ---------------------------------------------------------------------------
Test("Reference: the tag says market or lowest", function()
	Fresh()
	WithoutProvider(function()
		H.RecordSnapshot("i:880004", 2000, nil, nil, TODAY)
		local copper, _, tag = PE.GetReference("i:880004", { nowDay = TODAY })
		AssertEq(copper, 2000, "only a minimum buyout: it is the reference")
		AssertEq(tag, "lowest", "tagged as lowest, never as market")

		H.RecordSnapshot("i:880005", 2000, 2600, nil, TODAY)
		copper, _, tag = PE.GetReference("i:880005", { nowDay = TODAY })
		AssertEq(copper, 2000, "the latest minimum is the reference, the market is not")
		AssertEq(tag, "lowest", "tagged as lowest")

		H.RecordSnapshot("i:880011", nil, 2600, nil, TODAY)
		copper, _, tag = PE.GetReference("i:880011", { nowDay = TODAY })
		AssertEq(copper, 2600, "a market value is the reference when there is no minimum")
		AssertEq(tag, "typical", "tagged as market")
	end)
end)

Test("Tooltip: when the reference is only the minimum buyout, the market row reads a dash, never the minimum", function()
	Fresh()
	Agio.Config.Init()
	WithoutProvider(function()
		H.RecordSnapshot("i:880006", 3000, nil, nil, TODAY)
		local lines = Tooltip.BuildLinesForTests(880006)
		local byLeft = {}
		for i = 1, #lines do
			byLeft[lines[i].left] = lines[i].right
		end
		AssertEq(byLeft["Precio de mercado"], "—", "the market row says it has no market value")
		AssertTrue(byLeft["Mínimo hoy en subasta"] ~= nil and byLeft["Mínimo hoy en subasta"] ~= "—",
			"the today's AH low row keeps the real price")
	end)

	Fresh()
	WithoutProvider(function()
		H.RecordSnapshot("i:880007", 3000, 3900, nil, TODAY)
		local lines = Tooltip.BuildLinesForTests(880007)
		local market = nil
		for i = 1, #lines do
			if lines[i].left == "Precio de mercado" then
				market = lines[i].right
			end
		end
		AssertTrue(market ~= nil and market ~= "—", "a real market value is shown under Precio de mercado")
	end)
end)

Test("Column: the market column header is '% MERC.' in Spanish and '% MKT' in English (it compares with the server market value)", function()
	local savedLang = Agio.Config.Get("uiLanguage")
	local function Check(lang, header)
		Agio.Config.Set("uiLanguage", lang)
		AssertEq(OfferColumns.HeaderLabel("mktPct"), header, lang .. ": the market column keeps the market header")
		local layout = OfferColumns.ComputeLayout(480, 80)
		local found = false
		for i = 1, #layout do
			if layout[i].key == "mktPct" then
				found = true
				AssertEq(layout[i].label, header, lang .. ": the laid-out market column carries the market header")
			end
		end
		AssertTrue(found, lang .. ": the market column is laid out")
	end
	local ok, err = pcall(function()
		Check("es", "% MERC.")
		Check("en", "% MKT")
	end)
	Agio.Config.Set("uiLanguage", savedLang or "auto")
	if not ok then error(err, 0) end
end)

-- ---------------------------------------------------------------------------
-- 5. Dashboard inventory: reference only, never the NPC sell price
-- ---------------------------------------------------------------------------
Test("Dashboard: inventory value ignores vendorSell and skips items without a reference", function()
	Fresh()
	WithoutProvider(function()
		-- An NPC sell price exists (the client's item data) but there is no market value and no minimum buyout: not an
		-- auction value. The client's item data is stood in for the one item.
		local item = _G.C_Item or {}
		_G.C_Item = item
		local prevInfo = item.GetItemInfo
		item.GetItemInfo = function(id, ...)
			if id == 880008 then
				return "Vendor Only", nil, nil, nil, nil, nil, nil, nil, nil, nil, 1000
			end
			if prevInfo then
				return prevInfo(id, ...)
			end
			return nil
		end
		local ok, err = pcall(function()
			H.RecordSnapshot("i:880009", 400, nil, nil, TODAY)
			H.RecordSnapshot("i:880010", 500, 900, nil, TODAY)

			-- The Dashboard values the inventory through Agio.PriceEngine.ValueUnits (tests/inventory_consumers.lua).
			AssertEq(Agio.PriceEngine.ValueUnits({ ["i:880008"] = 3 }), 0, "the NPC-only item is worth nothing as an auction value")
			AssertEq(Agio.PriceEngine.ValueUnits({ ["i:880009"] = 2 }), 800, "the price of the item times quantity")
			AssertEq(Agio.PriceEngine.ValueUnits({ ["i:880010"] = 1 }), 500, "the latest minimum times quantity")
			AssertEq(Agio.PriceEngine.ValueUnits({ ["i:880008"] = 3, ["i:880009"] = 2, ["i:880010"] = 1 }), 1300,
				"the total is the sum of the reference values only")
		end)
		item.GetItemInfo = prevInfo
		if not ok then
			error(err, 0)
		end
	end)
end)

Test("Dashboard: an empty inventory is worth 0 with nothing unpriced", function()
	AssertEq(Agio.PriceEngine.ValueUnits({}), 0, "no items, no value")
end)
end
