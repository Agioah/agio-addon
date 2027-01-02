local Agio = _G.Agio or {}
_G.Agio = Agio

local SideChart = {}
Agio.UI.SideChartPanel = SideChart

-- The request button grows to its label (Text.FitButton) from this minimum; its row is never shorter than this height.
local REQUEST_BUTTON_MIN_WIDTH = 72
local REQUEST_ROW_MIN_HEIGHT = 26

-- Price chart ranges: 1D is the last 24 hours (one point per hour), 7D the last 7 days (one point per 6-hour bucket), 14D to 90D
-- daily ones. The series comes from PriceEngine.GetSeries; the axis spans the whole window, gaps included. There is no 1A.
-- A range longer than the downloaded history (priceDownload.historyRange, Core/PriceDownload.lua) is marked "Sin historial"
-- in the picker menu and, when chosen, a toast says where to enable it.
local RANGES = { "1D", "7D", "14D", "30D", "60D", "90D" }
SideChart.RANGES = RANGES

local function Text(key, ...)
	return Agio.Strings and Agio.Strings.T("ah", key, ...) or tostring(key)
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		chart_request_btn = { es = "Pedir historial", en = "Request history" },
		range_period = { es = "Periodo", en = "Period" },
		range_change_tip = { es = "Cambiar el periodo", en = "Change the period" },
		range_no_history = { es = "Sin historial", en = "No history" },
		range_1d = { es = "Último día", en = "Last day" },
		range_7d = { es = "Últimos 7 días", en = "Last 7 days" },
		range_14d = { es = "Últimos 14 días", en = "Last 14 days" },
		range_30d = { es = "Últimos 30 días", en = "Last 30 days" },
		range_60d = { es = "Últimos 60 días", en = "Last 60 days" },
		range_90d = { es = "Últimos 90 días", en = "Last 90 days" },
		chart_range_not_downloaded = {
			es = "No descargado: cámbialo en Configuración > Datos > Historial de precios.",
			en = "Not downloaded: change it in Settings > Data > Price history.",
		},
		chart_request_status = {
			es = "Historial pedido · disponible tras /reload",
			en = "History requested · available after /reload",
		},
		chart_pick_item = {
			es = "Selecciona un objeto para ver su historial de precios",
			en = "Select an item to see its price history",
		},
		house_horde = { es = "Horda", en = "Horde" },
		house_alliance = { es = "Alianza", en = "Alliance" },
		house_neutral = { es = "Blackwater", en = "Blackwater" },
		house_no_date = { es = "sin fecha", en = "no date" },
		date_short = { es = "%d/%m", en = "%m/%d" },
		age_now = { es = "ahora", en = "now" },
		age_minutes = { es = "hace %d min", en = "%d min ago" },
		age_hours = { es = "hace %d h", en = "%d h ago" },
		age_days = { es = "hace %d d", en = "%d d ago" },
		age_under_day = { es = "hace menos de 1 d", en = "less than 1 d ago" },
		stat_lowest = { es = "Mínimo actual", en = "Current minimum" },
		stat_usual = { es = "Precio normal", en = "Normal price" },
		stat_sales = { es = "Ventas/día", en = "Sales/day" },
		stat_breakeven = { es = "Equilibrio", en = "Break-even" },
		stat_cheapest = { es = "Más barato", en = "Cheapest" },
		own_sales = { es = "tú %s", en = "you %s" },
		own_sales_after = { es = " · tú %s", en = " · you %s" },
		decimal_mark = { es = ",", en = "." },
		cheapest_when = { es = "%s, %s", en = "%s, %s" },
		cheapest_tip_day = { es = "El %s: %+d %% frente al promedio", en = "On %s: %+d %% against the average" },
		cheapest_tip_hours = {
			es = "De %s: %+d %% frente al promedio",
			en = "From %s: %+d %% against the average",
		},
		cheapest_tip_sell = { es = "Mejor día para vender: %s (%+d %%)", en = "Best day to sell: %s (%+d %%)" },
		best_time_hours = { es = "%02d–%02d h", en = "%02d–%02d h" },
		mark_min_tip = { es = "El precio más bajo publicado.", en = "The lowest price listed." },
		mark_market_tip = { es = "El precio típico de venta.", en = "The typical selling price." },
		mark_history_tip = { es = "El precio habitual a largo plazo.", en = "The usual price over the long term." },
		mark_click_tip = { es = "Clic para ocultar o mostrar la línea.", en = "Click to hide or show the line." },
		wday_1 = { es = "domingo", en = "Sunday" },
		wday_2 = { es = "lunes", en = "Monday" },
		wday_3 = { es = "martes", en = "Tuesday" },
		wday_4 = { es = "miércoles", en = "Wednesday" },
		wday_5 = { es = "jueves", en = "Thursday" },
		wday_6 = { es = "viernes", en = "Friday" },
		wday_7 = { es = "sábado", en = "Saturday" },
	})
end

-- The three houses of the price row, in draw order: Horde, Alliance and Blackwater (the neutral house). Each house has its
-- colour token (UI/Theme/Store.lua palette), read through the theme and painted with Agio.Theme.Color.
local HOUSES = { "horde", "alliance", "neutral" }
local HOUSE_TOKEN = { horde = "houseHorde", alliance = "houseAlliance", neutral = "houseNeutral" }
local HOUSE_LABEL = { horde = "house_horde", alliance = "house_alliance", neutral = "house_neutral" }
local NEUTRAL_HOUSE = "neutral"
local FALLBACK_COLOR = { 0.5, 0.5, 0.5, 1 }
local MISSING = "--"

-- The geometry of the prototype's side panel (design/prototype/app.css: .aside, .ah-pp, .ah-house, .ah-stat; 1 CSS px =
-- 1 px). The content scrolls vertically when it is taller than the panel, as the prototype's aside does.
local PANEL_PAD = 16 -- the inset of the content on every side (.aside .in)
local DEFAULT_PANEL_W = 280 -- the width of the aside, used while the frame has no size yet
local LIVE_AGE_SEC = 3600 -- a current house's price younger than this reads "now"
-- The geometry above and the rest of it in one table: Create reads it as LAYOUT.NAME (one upvalue, not one per constant).
local LAYOUT = {
	PANEL_PAD = PANEL_PAD,
	DEFAULT_PANEL_W = DEFAULT_PANEL_W,
	SCROLL_BAR_W = 6, -- the scroll bar at the right edge of the panel; while it shows, the content is that much narrower
	SCROLL_WHEEL_STEP = 24,
	BLOCK_GAP = 12, -- between the blocks of the panel (.ah-pp and .ah-ppx gap)
	ICON_SIZE = 40, -- the framed item icon (.ico.lg2)
	RANGE_H = 18,
	RANGE_GAP = 6, -- between "Period" and its picker
	RANGE_LINE_GAP = 4, -- between them when the picker takes a second line
	CHART_PLOT_H = 150, -- the least height of the price chart, with its axis texts (ah.js: h 150)
	CHART_AXIS_H = 20, -- the line of its axis texts
	MARK_H = 22, -- the height of a chart mark's entry, all of it clickable
	MARK_TOP_GAP = 12,
	MARK_GAP = 6, -- between two marks (.ah-leg)
	MARK_PAD_X = 6, -- the inner padding of a mark on each side (.ah-leg button)
	MARK_W = 20, -- the colour mark of a series (.ah-sw)
	MARK_LINE_H = 3,
	REQUEST_H = 24, -- the small button row (.bt.sm)
	REQUEST_BUTTON_MIN_WIDTH = REQUEST_BUTTON_MIN_WIDTH,
	REQUEST_ICON = 14, -- the download icon of the request button
	REQUEST_ICON_GAP = 6,
	REQUEST_PAD_X = 10,
	REQUEST_TEXT_PAD = 20, -- the text padding of a small button (Theme.Button)
	REQUEST_STATUS_SIZE = 11,
	HOUSE_DOT = 8, -- the house colour dot (.ah-dot)
	HOUSE_NAME_LINE = 13.5, -- the line heights of a house card (10 px and 12 px texts at 1.35)
	HOUSE_VALUE_LINE = 16.2,
	HOUSE_PAD_X = 7, -- the house card padding and its border (.ah-house)
	HOUSE_PAD_Y = 5,
	HOUSE_CELL_GAP = 4, -- between the three house cards (grid gap 4px)
	HOUSE_NAME_GAP = 6, -- between the dot and the house name
	HOUSE_ROW_GAP = 8, -- the least room between the texts of a compact house row
	STAT_LINE = 16.8, -- the line height of a row of the block (.ah-stat, 12 px at 1.4)
	STAT_PAD_X = 11, -- the block padding and its border (.ah-stats)
	STAT_PAD_Y = 5,
	ROW_PAD = 4, -- the padding above and below a row (.ah-stat)
	CARD_ROW_GAP = 1, -- the rule line between two rows (1 px border)
	ROW_LABEL_GAP = 8, -- the least room between a row's label and its value on one line
	BROWSE_COL_MIN_W = 248, -- in Ver subasta the block and the house prices stand side by side from this width each
	LIVE_AGE_SEC = LIVE_AGE_SEC,
}

-- The rows of the block, in draw order. "lowest" shows only in Ver subasta, which has no offers table.
local ROWS = { "lowest", "usual", "sales", "breakeven", "cheapest" }
local ROW_LABEL = {
	lowest = "stat_lowest", usual = "stat_usual", sales = "stat_sales",
	breakeven = "stat_breakeven", cheapest = "stat_cheapest",
}

--- True when the open auction house is the neutral one (Blackwater). Closed or faction: the chart mode.
---@return boolean
function SideChart.IsNeutralMode()
	local AH = Agio.AH
	return AH ~= nil and type(AH.GetOpenHouse) == "function" and AH.GetOpenHouse() == NEUTRAL_HOUSE
end

--- The age line of a house price. `live` (the current house whose price is fresh: see UpdateHouseRow) reads "now".
--- Otherwise the age is minutes under an hour, hours under a day, else days, from `price.ageSec` (seconds). Without
--- `ageSec` the whole `price.ageDays` is the fallback: "hace N d" from one day on, else "hace menos de 1 d".
---@param price table|nil { copper, ageDays, ageSec, source }
---@param live? boolean true for the "now" text; nil reads as false
---@return string|nil
function SideChart.FormatAge(price, live)
	if live then
		return Text("age_now")
	end
	if type(price) ~= "table" then
		return nil
	end
	local sec = tonumber(price.ageSec)
	if sec then
		sec = math.max(0, sec)
		if sec < 3600 then
			return Text("age_minutes", math.max(1, math.floor(sec / 60)))
		end
		if sec < 86400 then
			return Text("age_hours", math.floor(sec / 3600))
		end
		return Text("age_days", math.floor(sec / 86400))
	end
	local days = tonumber(price.ageDays)
	if not days then
		return nil
	end
	if days >= 1 then
		return Text("age_days", math.floor(days))
	end
	return Text("age_under_day")
end

-- The money of a figure as the panel shows it (Money.FormatCompact), or "--" when there is no real value (0 or nil).
local function MoneyOrMissing(copper)
	if type(copper) == "number" and copper > 0 then
		return Agio.Money.FormatCompact(copper)
	end
	return MISSING
end

--- The cheapest price of one unit among the offers (`price` is the whole lot's). nil without offers.
---@param offers table[]
---@return number|nil
local function LowestUnitPrice(offers)
	local lowest = nil
	for i = 1, #offers do
		local unit = offers[i].unitPrice or offers[i].price
		if type(unit) == "number" and (lowest == nil or unit < lowest) then
			lowest = unit
		end
	end
	return lowest
end

-- A sales rate as the block writes it: a whole number from ten up, one decimal below, with the language's decimal mark.
-- nil without a rate.
local function RateText(n)
	if type(n) ~= "number" or n <= 0 then
		return nil
	end
	return (string.format(n >= 10 and "%.0f" or "%.1f", n):gsub("%.", Text("decimal_mark")))
end

local function Positive(n)
	return type(n) == "number" and n > 0 and n or nil
end

--- The figures of one house for one item: the market stats of the house file and the break-even of the own house's
--- reference price (PriceEngine.GetReference: the own house's latest price, the market when there is no lowest) at that
--- house's cut. A house the market data does not have shows the player's own last reading of it. No house gives no stats,
--- never an invented figure.
---@param key string the item key
---@param house string|nil "horde" | "alliance" | "neutral"
---@return table { stats: table|nil, breakEven: number|nil }
function SideChart.FiguresOf(key, house)
	local PE = Agio.PriceEngine
	local stats = nil
	if house ~= nil then
		stats = PE and type(PE.GetHouseStats) == "function" and PE.GetHouseStats(key, house) or nil
		if stats == nil and PE and type(PE.GetHouseQuote) == "function" then
			local quote = PE.GetHouseQuote(key, house)
			if quote and quote.lowest then
				stats = {
					lowest = quote.lowest,
					asOfDay = quote.lowestAt and math.floor(quote.lowestAt / 86400) or nil,
				}
			end
		end
	end
	local ownCopper = PE and type(PE.GetReference) == "function" and PE.GetReference(key) or nil
	local pct = Agio.Money.CutPctFor(house)
	return {
		stats = stats,
		breakEven = (type(ownCopper) == "number" and ownCopper > 0) and Agio.Money.BreakEven(ownCopper, pct) or nil,
	}
end

local ICON_FALLBACK = "Interface\\Icons\\INV_Misc_QuestionMark"
local ICON_FALLBACK_ID = 134400

-- SetTexture is not trusted: an empty string, an unmapped fileID or a stale path is accepted by the
-- call and leaves the texture blank (the iconBox then shows as an empty black square). The result is
-- read back with GetTexture() and the next candidate is tried; the question mark is guaranteed.
local function TextureAccepted(texture)
	if type(texture.GetTexture) ~= "function" then
		return true -- no read-back available: accept the call instead of looping
	end
	local got = texture:GetTexture()
	return got ~= nil and got ~= "" and got ~= 0
end

-- One diagnostic entry per item key: the header icon is checked once per item, never on every redraw.
local iconDiagLogged = {}

local function IconDiagKey(item)
	if type(item) ~= "table" then
		return "unknown"
	end
	if type(item.key) == "string" and item.key ~= "" then
		return item.key
	end
	return "i:" .. tostring(item.id or 0)
end

--- Logs (debug, once per item key) what the header texture really holds after the icon was applied:
--- the candidate count, the applied candidate, the read-back, visibility, alpha, size and frame level.
---@param texture Texture
---@param item table|nil
---@param candidateCount number
---@param applied number|string
local function DiagnoseIcon(texture, item, candidateCount, applied)
	if type(Agio.Log) ~= "function" then
		return
	end
	local key = IconDiagKey(item)
	if iconDiagLogged[key] then
		return
	end
	iconDiagLogged[key] = true
	Agio.SafeCall("ah.sidechart", "icon.diag.collect", function()
		local got = type(texture.GetTexture) == "function" and texture:GetTexture() or nil
		local shown = type(texture.IsShown) == "function" and texture:IsShown() == true or false
		local alpha = type(texture.GetAlpha) == "function" and texture:GetAlpha() or nil
		local width = type(texture.GetWidth) == "function" and texture:GetWidth() or nil
		local height = type(texture.GetHeight) == "function" and texture:GetHeight() or nil
		local parent = type(texture.GetParent) == "function" and texture:GetParent() or nil
		local level = nil
		if type(parent) == "table" and type(parent.GetFrameLevel) == "function" then
			level = parent:GetFrameLevel()
		end
		Agio.Log("debug", "ah.sidechart", "icon.diag", "Side chart header icon applied", {
			item = key,
			candidates = candidateCount,
			applied = applied,
			got = got,
			shown = shown,
			alpha = alpha,
			w = width,
			h = height,
			level = level,
		})
	end)
end

--- Applies the first icon candidate that the texture really accepts.
---@param texture Texture
---@param item table|nil
---@return number|string
local function ApplyItemIcon(texture, item)
	local info = Agio.ItemInfo
	-- The icon the item already carries comes first, as the item list's row draws it: the client lookups (IconCandidates)
	-- follow for an item without one, so the header never shows a different icon than the list.
	local candidates = {}
	local known = item and item.icon
	if (type(known) == "number" and known > 0) or (type(known) == "string" and known:find("%S")) then
		candidates[1] = known
	end
	local lookup = (info and type(info.IconCandidates) == "function") and info.IconCandidates(item) or {}
	for i = 1, #lookup do
		candidates[#candidates + 1] = lookup[i]
	end
	local applied = nil
	for i = 1, #candidates do
		local candidate = candidates[i]
		texture:SetTexture(candidate)
		if TextureAccepted(texture) then
			applied = candidate
			break
		end
	end
	if applied == nil then
		texture:SetTexture(ICON_FALLBACK)
		if TextureAccepted(texture) then
			applied = ICON_FALLBACK
		else
			texture:SetTexture(ICON_FALLBACK_ID)
			applied = ICON_FALLBACK_ID
		end
	end
	DiagnoseIcon(texture, item, #candidates, applied)
	return applied
end

SideChart.ApplyItemIcon = ApplyItemIcon
SideChart.ICON_FALLBACK = ICON_FALLBACK
SideChart.ICON_FALLBACK_ID = ICON_FALLBACK_ID

--- The side chart panel of the Auction House Buy and Sell tabs and of the Sniper (SideChart.Create).
---@class AHSideChartPanel: Frame
---@field tourParts table<string, Frame> the frames of the guided tour's zones: header, houses, range, chart, legend, stats
---@field SetHostAllowed fun(self: AHSideChartPanel, allowed: boolean|nil)
---@field SetBrowseLayout fun(self: AHSideChartPanel, on: boolean)
---@field HasItem fun(self: AHSideChartPanel): boolean
---@field GetIconTexture fun(self: AHSideChartPanel): Texture
---@field GetRequestControls fun(self: AHSideChartPanel): Frame, Button, FontString
---@field GetRangePicker fun(self: AHSideChartPanel): Button|nil, table
---@field ChooseRangeForTests fun(self: AHSideChartPanel, id: string)
---@field GetHouseRow fun(self: AHSideChartPanel): table, number
---@field GetRows fun(self: AHSideChartPanel): table
---@field GetMarks fun(self: AHSideChartPanel): table[]
---@field GetModeState fun(self: AHSideChartPanel): table
---@field GetHouseList fun(self: AHSideChartPanel): table|nil
---@field SetItem fun(self: AHSideChartPanel, item: table|nil)
---@field Refresh fun(self: AHSideChartPanel)

--- The chart widget of the panel (Agio.UI.ChartWidget, core): the series it draws and the series it shows.
---@class AHSideChartWidget: Frame
---@field SetData fun(self: AHSideChartWidget, points: table, minPoints: integer|nil, opts: table|nil)
---@field SetVisibleSeries fun(self: AHSideChartWidget, visible: table)

-- The date of a series point, the first x-axis label ("12/12"): an hour key for 1D and 7D, a day number for the daily ranges.
local function PointDate(point, range)
	local at = tonumber(point.at)
	if not at then
		return tostring(point.label or "")
	end
	if range == "1D" or range == "7D" then
		return date(Text("date_short"), math.floor(at) * 3600 + 1800)
	end
	return date(Text("date_short"), math.floor(at) * 86400 + 43200)
end

-- Computes a trailing moving average (up to 5 valid points) for longTerm when the series has no stored longTerm curve.
local function WithMovingAverage(series)
	local n = #series
	if n < 2 then
		return series
	end
	local out = {}
	local window = {}
	for i = 1, n do
		local pt = series[i]
		local val = (type(pt.typical) == "number" and pt.typical > 0 and pt.typical)
			or (type(pt.lowest) == "number" and pt.lowest > 0 and pt.lowest)
			or nil
		if val then
			window[#window + 1] = val
			if #window > 5 then
				table.remove(window, 1)
			end
		end
		if #window >= 1 then
			local sum = 0
			for j = 1, #window do
				sum = sum + window[j]
			end
			local copy = {}
			for k, v in pairs(pt) do
				copy[k] = v
			end
			copy.longTerm = math.floor(sum / #window + 0.5)
			out[i] = copy
		else
			out[i] = pt
		end
	end
	return out
end

-- The daily ranges (14D to 90D): every day gets a historical average. A stored positive longTerm is kept; a day without one gets
-- the median of the daily prices of the 60 days that end on it. The daily price of a day is its typical, else its lowest.
-- The window only holds days that have a reading, so it never reaches before the item's first reading (both ends stay inside
-- the item's data), and a day with no known price in its window has no value.
local DAILY_RANGES = { ["14D"] = true, ["30D"] = true, ["60D"] = true, ["90D"] = true }
local LONG_TERM_WINDOW_DAYS = 60

-- The daily price of one point: its typical, else its lowest. nil when it has neither.
---@param pt table
---@return number|nil
local function DailyPriceOf(pt)
	if type(pt.typical) == "number" and pt.typical > 0 then
		return pt.typical
	end
	if type(pt.lowest) == "number" and pt.lowest > 0 then
		return pt.lowest
	end
	return nil
end

-- The median of a list of copper values: the middle one, or the mean of the two middle ones rounded to the copper.
---@param values number[]
---@return number|nil
local function Median(values)
	local n = #values
	if n == 0 then
		return nil
	end
	table.sort(values)
	local half = math.floor(n / 2)
	if n % 2 == 1 then
		return values[half + 1]
	end
	return math.floor((values[half] + values[half + 1]) / 2 + 0.5)
end

-- The longTerm of every day of the 90D series (the source of all daily ranges): a map from the day key to the median of the daily
-- prices of the window that ends on that day. A day whose window has no price is absent from the map.
---@param ninety table[]
---@return table<number, number>
local function DailyMediansOf(ninety)
	local medians = {}
	for i = 1, #ninety do
		local day = ninety[i].at
		local values = {}
		for j = 1, #ninety do
			local at = ninety[j].at
			if at <= day and at > day - LONG_TERM_WINDOW_DAYS then
				local price = DailyPriceOf(ninety[j])
				if price then
					values[#values + 1] = price
				end
			end
		end
		medians[day] = Median(values)
	end
	return medians
end

-- A copy of a daily range's series in which every day without a stored positive longTerm carries its median (see above). `ninety`
-- is the 90D series of the item, read by PriceEngine.GetSeries: a day has the same value in every daily range. The points of
-- PriceEngine are never changed: each one is copied.
---@param series table[]
---@param ninety table[]
---@return table[]
local function WithDailyMedians(series, ninety)
	local medians = DailyMediansOf(ninety)
	local out = {}
	for i = 1, #series do
		local pt = series[i]
		local copy = {}
		for k, v in pairs(pt) do
			copy[k] = v
		end
		if not (type(pt.longTerm) == "number" and pt.longTerm > 0) then
			copy.longTerm = medians[pt.at]
		end
		out[i] = copy
	end
	return out
end

-- The series the chart draws, with the prototype's x-axis: the first point carries its date, the last one "now" and the middle
-- one no label. The labelled points are copies; the series of PriceEngine is not changed.
local function AxisSeries(series, range)
	local n = #series
	if n < 2 then
		return series
	end
	local out = {}
	for i = 1, n do
		out[i] = series[i]
	end
	local function Relabel(i, text)
		local copy = {}
		for k, v in pairs(series[i]) do
			copy[k] = v
		end
		copy.axisLabel = text
		out[i] = copy
	end
	Relabel(1, PointDate(series[1], range))
	Relabel(n, Text("age_now"))
	if n >= 3 then
		Relabel(math.floor((n + 1) / 2), "")
	end
	return out
end

-- The house the block reads: the neutral house while it is the open one, else the house the price row marks as current
-- (the open house, or the own house while the Auction House is closed).
local function StatsHouseFor(key)
	if SideChart.IsNeutralMode() then
		return NEUTRAL_HOUSE
	end
	local PE = Agio.PriceEngine
	local prices = (key and PE and type(PE.GetHousePrices) == "function" and PE.GetHousePrices(key)) or {}
	return prices.open or prices.own
end

---@param parent Frame
---@return AHSideChartPanel
function SideChart.Create(parent)
	local Theme = Agio.Theme
	local panel = CreateFrame("Frame", nil, parent)
	---@cast panel AHSideChartPanel
	-- The outer box, the background and the border of the side panel belong to the window (BuyView): the panel paints none.

	local currentItem = nil
	local currentRange = "30D"
	local rangeItems = {}
	local rangePicker = nil
	local Refresh
	local Layout
	local CurrentKey
	-- The prices by house show with or without Agio Sync: without it they are the player's own readings and the desktop-app data.
	-- Read on each draw; a change draws the panel again, because the prices it has are others.
	local syncOn = false
	local browseLayout = false
	local hostAllowed = true
	local drawSeq = 0
	local houseRowH = 0
	-- What Refresh decided for the item shown. Layout reads these flags: a frame's IsShown is not used in a layout pass.
	local shownRange = false
	local shownChart = false
	local shownStats = false
	local shownRequest = false
	-- The best time of the item shown (PriceEngine.GetBestTime), read with the chart; nil until then and without a chart.
	local bestTime = nil
	local bestTimeKey = nil
	local rowsSignature = nil
	local modeNeutral = false

	-- The scroll area of the panel: the content is its scroll child and is laid out as one column from the top (the prototype's
	-- aside scrolls the same way when its content is taller than the window).
	local scrollWrap, _, content = Agio.Kit.CreateSlimScrollFrame(panel, { barWidth = LAYOUT.SCROLL_BAR_W, wheelStep = LAYOUT.SCROLL_WHEEL_STEP })
	-- The area reaches the edges of the panel (the prototype's aside scrolls whole): the bar runs along the right edge and the
	-- padding above and below the blocks scrolls with them.
	scrollWrap:SetPoint("TOPLEFT", panel, "TOPLEFT", LAYOUT.PANEL_PAD, 0)
	scrollWrap:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -1, 0)

	-- The header: the framed item icon (LAYOUT.ICON_SIZE, the prototype's .ico.lg2) and the item name beside it.
	local header = CreateFrame("Frame", nil, content)
	header:SetHeight(LAYOUT.ICON_SIZE)

	local iconBox = CreateFrame("Frame", nil, header)
	iconBox:SetSize(LAYOUT.ICON_SIZE, LAYOUT.ICON_SIZE)
	iconBox:SetPoint("TOPLEFT", header, "TOPLEFT", 0, 0)

	-- The icon lives on its own child frame, raised above iconBox and any frame a skin adds to it: a
	-- region of iconBox is drawn beneath its child frames, so a skin frame could hide an ARTWORK texture.
	local iconHolder = CreateFrame("Frame", nil, iconBox)
	iconHolder:SetPoint("TOPLEFT", iconBox, "TOPLEFT", 1, -1)
	iconHolder:SetPoint("BOTTOMRIGHT", iconBox, "BOTTOMRIGHT", -1, 1)
	iconHolder:SetFrameLevel(iconBox:GetFrameLevel() + 3)

	local iconTex = iconHolder:CreateTexture(nil, "OVERLAY")
	iconTex:SetAllPoints(iconHolder)
	iconTex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	Theme.PaintItemIcon(iconBox, nil, iconTex)
	iconTex:SetAlpha(1)

	local itemName = Theme.CreateText(header, "body", "text")
	itemName:SetPoint("LEFT", iconBox, "RIGHT", 8, Theme.Text.MiddleY("body"))
	itemName:SetPoint("RIGHT", header, "RIGHT", 0, 0)
	itemName:SetJustifyH("LEFT")
	itemName:SetWordWrap(false)

	local hdrTipHit = CreateFrame("Frame", nil, header)
	hdrTipHit:SetPoint("TOPLEFT", iconBox, "TOPLEFT", 0, 0)
	hdrTipHit:SetPoint("BOTTOMRIGHT", itemName, "BOTTOMRIGHT", 0, -2)
	hdrTipHit:EnableMouse(true)
	-- Above the icon holder so the tooltip gets the mouse over the icon; the frame has no regions, so it
	-- never covers the icon.
	hdrTipHit:SetFrameLevel(iconHolder:GetFrameLevel() + 1)
	hdrTipHit:SetScript("OnEnter", function(self)
		if currentItem and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
			Agio.Kit.ShowItemTooltip(self, currentItem)
		end
	end)
	hdrTipHit:SetScript("OnLeave", function()
		if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
			Agio.Kit.HideItemTooltip()
		end
	end)

	-- The chart period: "Periodo" and the minimal picker (underlined text with a chevron opening a menu), never a row of
	-- period buttons. A range longer than the downloaded history is marked "Sin historial" in the menu; choosing it
	-- shows a toast saying where to enable it.
	local rangeBar = CreateFrame("Frame", nil, content)
	rangeBar:SetHeight(LAYOUT.RANGE_H)

	local rangeLabel = Theme.CreateText(rangeBar, "small", "muted")
	rangeLabel:SetPoint("LEFT", rangeBar, "LEFT", 0, 0)
	rangeLabel:SetWordWrap(false)
	rangeLabel:SetText(Text("range_period"))
	for i = 1, #RANGES do
		local rk = RANGES[i]
		rangeItems[i] = { id = rk, label = Text("range_" .. rk:lower()) }
	end
	local function ChooseRange(id)
		local pd = Agio.Config.Get("priceDownload")
		local setting = type(pd) == "table" and pd.historyRange or "none"
		if not Agio.PriceDownload.RangeDownloaded(setting, id) then
			if rangePicker then
				rangePicker:SetValue(currentRange)
			end
			local message = Text("range_" .. id:lower()) .. ": " .. Text("chart_range_not_downloaded")
			if Agio.Kit and type(Agio.Kit.Notify) == "function" then
				Agio.Kit.Notify(message, "info")
			end
			return
		end
		currentRange = id
		Refresh()
	end
	if Theme.Choice and Theme.Choice.CreateMinimalPicker then
		rangePicker = Theme.Choice.CreateMinimalPicker(rangeBar, rangeItems, currentRange, ChooseRange,
			{ header = Text("range_period"), tooltip = Text("range_change_tip"), small = true })
		rangePicker:SetPoint("LEFT", rangeLabel, "RIGHT", LAYOUT.RANGE_GAP, 1)
	end
	---@param id string
	function panel:ChooseRangeForTests(id)
		ChooseRange(id)
	end

	local chart = Agio.UI.ChartWidget.Create(content, { plain = true })

	-- The chart's marks: one clickable entry per series, the colour alone, and a tooltip with its name. A hidden series
	-- stays dimmed.
	local legend = CreateFrame("Frame", nil, content)
	legend:SetHeight(LAYOUT.MARK_H)

	local visibleSeries = { lowest = true, typical = true, longTerm = true }
	local legendItems = {}
	local RefreshLegend
	local function AddLegendItem(nameKey, tipKey, seriesKey, token)
		local btn = CreateFrame("Button", nil, legend)
		local sw = btn:CreateTexture(nil, "OVERLAY")
		sw:SetSize(LAYOUT.MARK_W, LAYOUT.MARK_LINE_H)
		sw:SetPoint("LEFT", btn, "LEFT", LAYOUT.MARK_PAD_X, 0)
		btn:SetScript("OnEnter", function(self)
			Theme.Paint(self, "menu.item", { hover = true })
			Theme.Tooltip.ShowLines(self, {
				Agio.Strings.T("core", nameKey),
				Text(tipKey),
				{ text = Text("mark_click_tip"), muted = true },
			}, "ANCHOR_BOTTOMRIGHT")
		end)
		btn:SetScript("OnLeave", function(self)
			Theme.Paint(self, "menu.item", { hover = false })
			Theme.Tooltip.Hide()
		end)
		btn:SetScript("OnClick", function()
			visibleSeries[seriesKey] = not visibleSeries[seriesKey]
			if chart.SetVisibleSeries then
				chart:SetVisibleSeries(visibleSeries)
			end
			RefreshLegend()
		end)
		legendItems[#legendItems + 1] = { btn = btn, sw = sw, seriesKey = seriesKey, token = token }
	end
	AddLegendItem("chart_min", "mark_min_tip", "lowest", "good")
	AddLegendItem("chart_market", "mark_market_tip", "typical", "acc")
	AddLegendItem("chart_long_term", "mark_history_tip", "longTerm", "hist")

	-- The marks show only while the chart draws history: without a curve there is nothing to show or hide.
	local shownMarks = false
	local function SetMarksShown(on)
		if shownMarks ~= on and type(Agio.Log) == "function" then
			Agio.Log("debug", "ah.sidechart", "marks.shown", "Chart marks shown or hidden", { shown = on })
		end
		shownMarks = on
		legend:SetShown(on)
	end

	-- Places the marks from left to right, on one line, and paints them.
	RefreshLegend = function()
		local itemW = 2 * LAYOUT.MARK_PAD_X + LAYOUT.MARK_W
		for i = 1, #legendItems do
			local it = legendItems[i]
			local r, g, b = Theme.Get(it.token)
			Agio.Theme.Color(it.sw, "series", r, g, b, 1)
			it.btn:ClearAllPoints()
			it.btn:SetSize(itemW, LAYOUT.MARK_H)
			it.btn:SetPoint("TOPLEFT", legend, "TOPLEFT", (i - 1) * (itemW + LAYOUT.MARK_GAP), 0)
			it.btn:SetAlpha((visibleSeries[it.seriesKey] ~= false) and 1 or 0.35)
		end
	end
	RefreshLegend()
	if Theme.OnChange then
		Theme.OnChange(RefreshLegend)
	end

	-- The price row of the three houses: a card per house (a bordered box), the round dot and the name, the price and the age
	-- line. The open house (the own house while the Auction House is closed) is washed with the accent. A missing price reads
	-- "--". The row is shown with or without Agio Sync.
	local houseRow = CreateFrame("Frame", nil, content)
	local houseCells = {}
	for i = 1, #HOUSES do
		local house = HOUSES[i]
		local cell = CreateFrame("Frame", nil, houseRow)
		Theme.Paint(cell, "inset")
		local dot = Agio.Kit.CreateRoundDot(cell, LAYOUT.HOUSE_DOT)
		local label = Theme.CreateText(cell, "tiny", "muted")
		label:SetJustifyH("LEFT")
		label:SetWordWrap(false)
		label:SetText(Text(HOUSE_LABEL[house]))
		local value = Theme.CreateText(cell, "small_strong", "text")
		value:SetJustifyH("LEFT")
		value:SetWordWrap(false)
		local age = Theme.CreateText(cell, "tiny", "muted")
		age:SetJustifyH("LEFT")
		age:SetWordWrap(false)
		houseCells[house] = {
			frame = cell, dot = dot, label = label, value = value, age = age,
			current = false, hasPrice = false, ageText = "",
		}
	end

	-- The same three houses as compact rows in one block, for a panel where a card cannot show its whole price. Built the
	-- first time it is needed. The ages stand on the rows when all of them fit, else each is in its row's tooltip.
	local houseList = nil
	local function HouseList()
		if houseList then
			return houseList
		end
		local block = CreateFrame("Frame", nil, houseRow)
		Theme.Paint(block, "panel")
		local list = { block = block, rows = {} }
		for i = 1, #HOUSES do
			local house = HOUSES[i]
			local frame = CreateFrame("Frame", nil, block)
			local row = { frame = frame, ageInTip = false, stacked = false }
			row.dot = Agio.Kit.CreateRoundDot(frame, LAYOUT.HOUSE_DOT)
			row.label = Theme.CreateText(frame, "small", "muted")
			row.label:SetJustifyH("LEFT")
			row.label:SetWordWrap(false)
			row.label:SetText(Text(HOUSE_LABEL[house]))
			row.value = Theme.CreateText(frame, "small_strong", "text")
			row.value:SetJustifyH("RIGHT")
			row.value:SetWordWrap(false)
			row.age = Theme.CreateText(frame, "tiny", "muted")
			row.age:SetJustifyH("RIGHT")
			row.age:SetWordWrap(false)
			row.rule = frame:CreateTexture(nil, "OVERLAY")
			row.rule:SetHeight(LAYOUT.CARD_ROW_GAP)
			local ruleTok = Agio.Theme.Token("rule")
			Agio.Theme.Color(row.rule, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)
			frame:EnableMouse(true)
			frame:SetScript("OnEnter", function(self)
				if not row.ageInTip then
					return
				end
				Theme.Tooltip.ShowLines(self, {
					Text(HOUSE_LABEL[house]),
					row.value:GetText(),
					{ text = houseCells[house].ageText, muted = true },
				}, "ANCHOR_LEFT")
			end)
			frame:SetScript("OnLeave", function() Theme.Tooltip.Hide() end)
			list.rows[house] = row
		end
		houseList = list
		return list
	end

	-- The block of rows (the prototype's .pn.ah-stats): a label on the left and its value on the right, with a muted second
	-- part for the player's own sales. A row without data is not shown.
	local statsFrame = CreateFrame("Frame", nil, content)
	Theme.Paint(statsFrame, "panel")
	local rows = {}
	local ShowCheapestTip
	for i = 1, #ROWS do
		local id = ROWS[i]
		local frame = CreateFrame("Frame", nil, statsFrame)
		local lbl = Theme.CreateText(frame, "small", "muted")
		lbl:SetJustifyH("LEFT")
		lbl:SetWordWrap(false)
		lbl:SetText(Text(ROW_LABEL[id]))
		local val = Theme.CreateText(frame, "small", "text")
		val:SetJustifyH("RIGHT")
		val:SetWordWrap(false)
		local extra = Theme.CreateText(frame, "small", "muted")
		extra:SetJustifyH("RIGHT")
		extra:SetWordWrap(false)
		local rule = frame:CreateTexture(nil, "OVERLAY")
		rule:SetHeight(LAYOUT.CARD_ROW_GAP)
		local ruleTok = Agio.Theme.Token("rule")
		Agio.Theme.Color(rule, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)
		frame:Hide()
		rows[id] = { frame = frame, label = lbl, value = val, extra = extra, rule = rule, shown = false, top = 0, height = 0 }
	end
	rows.cheapest.frame:EnableMouse(true)
	rows.cheapest.frame:SetScript("OnEnter", function(self) ShowCheapestTip(self) end)
	rows.cheapest.frame:SetScript("OnLeave", function() Theme.Tooltip.Hide() end)

	local function SetRow(id, value, extra)
		local row = rows[id]
		row.shown = value ~= nil or extra ~= nil
		row.value:SetText(value or "")
		row.extra:SetText(extra or "")
		row.frame:SetShown(row.shown)
	end

	local function WeekdayName(wday)
		return Text("wday_" .. tostring(wday))
	end

	local function HoursText(bucket)
		local startH = (bucket or 0) * 6
		return Text("best_time_hours", startH, startH + 6)
	end

	-- The tooltip of "Cheapest": how far each recommendation is from the average, and the best day to sell (#217).
	function ShowCheapestTip(owner)
		local bt = bestTime
		if not bt then
			return
		end
		local lines = { Text("stat_cheapest") }
		if bt.hasDays then
			lines[#lines + 1] = Text("cheapest_tip_day", WeekdayName(bt.buyDay), bt.buyDayPct or 0)
		end
		if bt.hasHours then
			lines[#lines + 1] = Text("cheapest_tip_hours", HoursText(bt.buyBucket), bt.buyBucketPct or 0)
		end
		if bt.hasDays then
			lines[#lines + 1] = Text("cheapest_tip_sell", WeekdayName(bt.sellDay), bt.sellDayPct or 0)
		end
		Theme.Tooltip.ShowLines(owner, lines)
	end

	-- Which rows show: the block is hidden with none. Logged when the set changes (no item or player names).
	local function RowsChanged()
		local ids = {}
		for i = 1, #ROWS do
			if rows[ROWS[i]].shown then
				ids[#ids + 1] = ROWS[i]
			end
		end
		shownStats = #ids > 0
		statsFrame:SetShown(shownStats)
		local signature = table.concat(ids, ",")
		if signature ~= rowsSignature and type(Agio.Log) == "function" then
			rowsSignature = signature
			Agio.Log("debug", "ah.sidechart", "rows.shown", "Side panel rows changed",
				{ rows = signature, neutral = modeNeutral, browse = browseLayout })
		end
	end

	local function UpdateCheapest()
		local bt = bestTime
		local day = bt and bt.hasDays and WeekdayName(bt.buyDay) or nil
		local hours = bt and bt.hasHours and HoursText(bt.buyBucket) or nil
		local text = day or hours
		if day and hours then
			text = Text("cheapest_when", day, hours)
		end
		SetRow("cheapest", text)
		RowsChanged()
	end

	-- Shown instead of the whole content while no item is selected: a chart icon, then the message, as the prototype's .empty
	-- (40 px from the top of the content, 8 px between the icon and the text). The message keeps the dim 11 role of the offers
	-- empty state.
	-- The icon and the message form one group of 66 px (28 px icon, 8 px gap, a 30 px message), centred in the content on
	-- both axes: the icon's top is half the group above the panel's centre, the message follows 8 px under the icon.
	local EMPTY_ICON, EMPTY_GAP, EMPTY_TEXT_H = 28, 8, 30
	local EMPTY_GROUP_TOP = (EMPTY_ICON + EMPTY_GAP + EMPTY_TEXT_H) / 2
	local emptyIcon = panel:CreateTexture(nil, "ARTWORK")
	emptyIcon:SetSize(EMPTY_ICON, EMPTY_ICON)
	emptyIcon:SetPoint("TOP", panel, "CENTER", 0, EMPTY_GROUP_TOP)
	Theme.Icons.Bind(emptyIcon, "chart", "muted")
	emptyIcon:Hide()
	local emptyLbl = Theme.CreateText(panel, "dim", 11)
	emptyLbl:SetPoint("TOPLEFT", panel, "CENTER", LAYOUT.PANEL_PAD, EMPTY_GROUP_TOP - (EMPTY_ICON + EMPTY_GAP))
	emptyLbl:SetPoint("TOPRIGHT", panel, "CENTER", -LAYOUT.PANEL_PAD, EMPTY_GROUP_TOP - (EMPTY_ICON + EMPTY_GAP))
	emptyLbl:SetHeight(EMPTY_TEXT_H)
	emptyLbl:SetJustifyH("CENTER")
	emptyLbl:SetWordWrap(true)

	-- The request row: "Request history" (a button with the download icon) and its status text while the request waits for the
	-- next /reload. "Request history" is a permanent mark: once pressed, the button stays marked and nothing unmarks it.
	local requestRow = CreateFrame("Frame", nil, content)
	local requestBtn = Theme.Button.Create(requestRow, { variant = "small", text = Text("chart_request_btn"), height = LAYOUT.REQUEST_H,
		width = LAYOUT.REQUEST_BUTTON_MIN_WIDTH, onClick = function()
		local key = CurrentKey()
		if key and Agio.HistoryWanted then
			Agio.HistoryWanted.MarkRequested(key)
			panel:Refresh()
		end
	end })
	requestBtn:SetPoint("RIGHT", requestRow, "RIGHT", 0, 0)
	local requestIcon = requestBtn:CreateTexture(nil, "ARTWORK")
	requestIcon:SetSize(LAYOUT.REQUEST_ICON, LAYOUT.REQUEST_ICON)
	requestIcon:SetPoint("LEFT", requestBtn, "LEFT", LAYOUT.REQUEST_PAD_X, 0)
	Theme.Icon(requestIcon, "download", "text")
	if requestBtn._label then
		requestBtn._label:ClearAllPoints()
		requestBtn._label:SetPoint("LEFT", requestIcon, "RIGHT", LAYOUT.REQUEST_ICON_GAP, 0)
	end
	local requestStatus = Theme.CreateText(requestRow, "dim", LAYOUT.REQUEST_STATUS_SIZE)
	requestStatus:SetPoint("TOPLEFT", requestRow, "TOPLEFT", 0, 0)
	requestStatus:SetPoint("BOTTOMLEFT", requestRow, "BOTTOMLEFT", 0, 0)
	requestStatus:SetPoint("RIGHT", requestBtn, "LEFT", -8, 0)
	requestStatus:SetJustifyH("LEFT")
	requestStatus:SetJustifyV("MIDDLE")
	requestStatus:SetWordWrap(true)
	requestStatus:Hide()

	local function ResolveItemKey(item)
		if not item then return nil end
		if type(item.key) == "string" and item.key ~= "" then
			return item.key
		end
		if item.itemKey then
			return Agio.AH.Api.KeyString(item.itemKey)
		end
		if item.id then
			return "i:" .. tostring(item.id)
		end
		return nil
	end

	-- The item key the panel reads prices and history under (the price engine's key).
	function CurrentKey()
		if not currentItem then
			return nil
		end
		return ResolveItemKey(currentItem) or ("i:" .. tostring(currentItem.id or 0))
	end

	-- Places a frame at (x, y) below the top of the content, with its width and, when given, its height.
	local function Place(frame, x, y, w, h)
		frame:ClearAllPoints()
		frame:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
		frame:SetWidth(math.max(1, w))
		if h then
			frame:SetHeight(math.max(1, h))
		end
	end

	-- The natural width of a text: a width set earlier would cut it, so it is cleared before measuring.
	local function NaturalWidth(fs)
		fs:SetWidth(0)
		return Theme.MeasureText(fs, 0) or 0
	end

	local function PaintDot(dot, house, hasPrice)
		local color = Theme.Token(HOUSE_TOKEN[house]) or FALLBACK_COLOR
		dot:SetVertexColor(color[1], color[2], color[3], (color[4] or 1) * (hasPrice and 1 or 0.35))
	end

	-- Whether the three cards at width w show every price whole.
	local function CardsFit(w)
		local cellW = (w - (#HOUSES - 1) * LAYOUT.HOUSE_CELL_GAP) / #HOUSES
		for i = 1, #HOUSES do
			if NaturalWidth(houseCells[HOUSES[i]].value) > cellW - 2 * LAYOUT.HOUSE_PAD_X then
				return false
			end
		end
		return true
	end

	-- Lays the houses out as compact rows at width w: dot, name and price, with the ages before the prices when all of them fit. A
	-- price that does not fit beside the name takes a second line, so it is never cut. Returns the height of the block.
	local function LayoutHouseList(w)
		local list = HouseList()
		local innerW = math.max(1, w - 2 * LAYOUT.STAT_PAD_X)
		local nameX = LAYOUT.HOUSE_DOT + LAYOUT.HOUSE_NAME_GAP
		local y = LAYOUT.STAT_PAD_Y
		-- One rule for the block's ages: all the rows that have one show it, or none does.
		local showAges = true
		for i = 1, #HOUSES do
			local house = HOUSES[i]
			local cell, row = houseCells[house], list.rows[house]
			cell.frame:Hide()
			PaintDot(row.dot, house, cell.hasPrice)
			row.value:SetText(cell.value:GetText())
			row.age:SetText(cell.ageText)
			local nameW, valueW = NaturalWidth(row.label), NaturalWidth(row.value)
			local ageW = NaturalWidth(row.age)
			-- Each text is given its whole width: none of them may be left without one, or cut.
			row.label:SetWidth(nameW)
			row.value:SetWidth(valueW)
			row.age:SetWidth(ageW)
			local line = math.max(LAYOUT.STAT_LINE, row.label:GetStringHeight() or 0, row.value:GetStringHeight() or 0)
			row.stacked = nameX + nameW + LAYOUT.HOUSE_ROW_GAP + valueW > innerW
			if cell.ageText ~= ""
				and (row.stacked or nameX + nameW + ageW + valueW + 2 * LAYOUT.HOUSE_ROW_GAP > innerW) then
				showAges = false
			end
			local h = (row.stacked and 2 or 1) * line + 2 * LAYOUT.ROW_PAD
			local nameMid = LAYOUT.ROW_PAD + line / 2
			local valueMid = row.stacked and (nameMid + line) or nameMid
			row.frame:ClearAllPoints()
			row.frame:SetPoint("TOPLEFT", list.block, "TOPLEFT", LAYOUT.STAT_PAD_X, -y)
			row.frame:SetSize(innerW, h)
			row.dot:ClearAllPoints()
			row.dot:SetPoint("LEFT", row.frame, "TOPLEFT", 0, -nameMid)
			row.label:ClearAllPoints()
			row.label:SetPoint("LEFT", row.frame, "TOPLEFT", nameX, -nameMid)
			row.value:ClearAllPoints()
			row.value:SetPoint("RIGHT", row.frame, "TOPRIGHT", 0, -valueMid)
			row.age:ClearAllPoints()
			row.age:SetPoint("RIGHT", row.value, "LEFT", -LAYOUT.HOUSE_ROW_GAP, 0)
			row.rule:ClearAllPoints()
			row.rule:SetPoint("TOPLEFT", row.frame, "BOTTOMLEFT", 0, 0)
			row.rule:SetPoint("TOPRIGHT", row.frame, "BOTTOMRIGHT", 0, 0)
			row.rule:SetShown(i < #HOUSES)
			y = y + h + LAYOUT.CARD_ROW_GAP
		end
		for i = 1, #HOUSES do
			local house = HOUSES[i]
			local row, hasAge = list.rows[house], houseCells[house].ageText ~= ""
			row.ageInTip = hasAge and not showAges
			row.age:SetShown(hasAge and showAges)
		end
		local blockH = math.max(1, math.floor(y - LAYOUT.CARD_ROW_GAP + LAYOUT.STAT_PAD_Y + 0.5))
		list.block:ClearAllPoints()
		list.block:SetPoint("TOPLEFT", houseRow, "TOPLEFT", 0, 0)
		list.block:SetSize(w, blockH)
		list.block:Show()
		return blockH
	end

	-- Lays out the house prices at width w for the current font sizes: three equal cards, each as tall as its lines measure,
	-- the value and the age line under the name; compact rows when a card cannot show its whole price. Returns the height.
	local function LayoutHouseRow(w)
		if not CardsFit(w) then
			houseRowH = LayoutHouseList(w)
			houseRow:SetSize(w, houseRowH)
			return houseRowH
		end
		if houseList then
			houseList.block:Hide()
		end
		local cellW = math.max(1, (w - (#HOUSES - 1) * LAYOUT.HOUSE_CELL_GAP) / #HOUSES)
		local inner = math.max(1, cellW - 2 * LAYOUT.HOUSE_PAD_X)
		local tallest = 0
		for i = 1, #HOUSES do
			local house = HOUSES[i]
			local cell = houseCells[house]
			cell.frame:Show()
			PaintDot(cell.dot, house, cell.hasPrice)

			cell.label:SetWidth(math.max(1, inner - LAYOUT.HOUSE_DOT - LAYOUT.HOUSE_NAME_GAP))
			cell.value:SetWidth(inner)
			cell.age:SetWidth(inner)
			-- Each line is as tall as the prototype's, and grows with a larger text size; its text stands in the middle of it.
			local rowH = math.max(LAYOUT.HOUSE_NAME_LINE, cell.label:GetStringHeight() or 0)
			local valueH = math.max(LAYOUT.HOUSE_VALUE_LINE, cell.value:GetStringHeight() or 0)
			local ageH = (cell.ageText ~= "") and math.max(LAYOUT.HOUSE_NAME_LINE, cell.age:GetStringHeight() or 0) or 0
			local rowMid = LAYOUT.HOUSE_PAD_Y + rowH / 2
			local valueMid = LAYOUT.HOUSE_PAD_Y + rowH + valueH / 2
			local ageMid = LAYOUT.HOUSE_PAD_Y + rowH + valueH + ageH / 2
			local bottom = math.floor(2 * LAYOUT.HOUSE_PAD_Y + rowH + valueH + ageH + 0.5)

			cell.frame:ClearAllPoints()
			cell.frame:SetPoint("TOPLEFT", houseRow, "TOPLEFT", (i - 1) * (cellW + LAYOUT.HOUSE_CELL_GAP), 0)
			cell.frame:SetSize(cellW, bottom)
			cell.dot:ClearAllPoints()
			cell.dot:SetPoint("LEFT", cell.frame, "TOPLEFT", LAYOUT.HOUSE_PAD_X, -rowMid)
			cell.label:ClearAllPoints()
			cell.label:SetPoint("LEFT", cell.frame, "TOPLEFT", LAYOUT.HOUSE_PAD_X + LAYOUT.HOUSE_DOT + LAYOUT.HOUSE_NAME_GAP, -rowMid)
			cell.value:ClearAllPoints()
			cell.value:SetPoint("LEFT", cell.frame, "TOPLEFT", LAYOUT.HOUSE_PAD_X, -valueMid)
			cell.age:ClearAllPoints()
			cell.age:SetPoint("LEFT", cell.frame, "TOPLEFT", LAYOUT.HOUSE_PAD_X, -ageMid)
			tallest = math.max(tallest, bottom)
		end
		houseRowH = math.max(1, tallest)
		houseRow:SetSize(w, houseRowH)
		return houseRowH
	end

	-- Lays the shown rows out in the block at width w, with a rule between two rows. A row whose label and value do not fit
	-- side by side (a narrow panel, a large text) puts the value on a second line. Returns the height of the block.
	local function LayoutStats(w)
		local y = LAYOUT.STAT_PAD_Y
		local innerW = math.max(1, w - 2 * LAYOUT.STAT_PAD_X)
		local last = nil
		for i = 1, #ROWS do
			local row = rows[ROWS[i]]
			if row.shown then
				local line = math.max(LAYOUT.STAT_LINE, row.label:GetStringHeight() or 0, row.value:GetStringHeight() or 0,
					row.extra:GetStringHeight() or 0)
				local hasExtra = (row.extra:GetText() or "") ~= ""
				local valueW = (row.value:GetStringWidth() or 0) + (hasExtra and row.extra:GetStringWidth() or 0)
				row.stacked = (row.label:GetStringWidth() or 0) + LAYOUT.ROW_LABEL_GAP + valueW > innerW
				local h = (row.stacked and 2 or 1) * line + 2 * LAYOUT.ROW_PAD
				-- The middle of the label and of the value, from the top of the row.
				local labelMid = LAYOUT.ROW_PAD + line / 2
				local valueMid = row.stacked and (labelMid + line) or labelMid
				row.top, row.height = y, h
				row.frame:ClearAllPoints()
				row.frame:SetPoint("TOPLEFT", statsFrame, "TOPLEFT", LAYOUT.STAT_PAD_X, -y)
				row.frame:SetSize(innerW, h)
				row.label:ClearAllPoints()
				row.label:SetPoint("LEFT", row.frame, "TOPLEFT", 0, -labelMid)
				row.extra:ClearAllPoints()
				row.extra:SetPoint("RIGHT", row.frame, "TOPRIGHT", 0, -valueMid)
				row.value:ClearAllPoints()
				if hasExtra then
					row.value:SetPoint("RIGHT", row.extra, "LEFT", 0, 0)
				else
					row.value:SetPoint("RIGHT", row.frame, "TOPRIGHT", 0, -valueMid)
				end
				row.rule:ClearAllPoints()
				row.rule:SetPoint("TOPLEFT", row.frame, "BOTTOMLEFT", 0, 0)
				row.rule:SetPoint("TOPRIGHT", row.frame, "BOTTOMRIGHT", 0, 0)
				row.rule:Show()
				last = row
				y = y + h + LAYOUT.CARD_ROW_GAP
			end
		end
		if last then
			last.rule:Hide()
		end
		local blockH = math.max(1, math.floor(y - LAYOUT.CARD_ROW_GAP + LAYOUT.STAT_PAD_Y + 0.5))
		statsFrame:SetSize(w, blockH)
		return blockH
	end

	-- The request row: its height (never shorter than the button, grown by the status text) and the pinned width of the button
	-- (its text, the icon and the padding). Returns the height.
	local function LayoutRequestRow(w)
		local textH = requestStatus:GetStringHeight() or 0
		local textW = Theme.MeasureText(requestBtn._label, 0) or 0
		local btnW = math.max(LAYOUT.REQUEST_BUTTON_MIN_WIDTH, textW + LAYOUT.REQUEST_TEXT_PAD + LAYOUT.REQUEST_ICON + LAYOUT.REQUEST_ICON_GAP)
		requestBtn._twPinnedWidth = btnW
		requestBtn:SetWidth(btnW)
		requestRow:SetWidth(math.max(1, w))
		return math.max(LAYOUT.REQUEST_H, textH + 6)
	end

	-- "Period" and its picker on one line, or the picker under the label when both do not fit. Returns the height.
	local function LayoutRangeBar(w)
		if not rangePicker then
			return LAYOUT.RANGE_H
		end
		local labelW = Theme.MeasureText(rangeLabel, 0) or 0
		rangeLabel:ClearAllPoints()
		rangePicker:ClearAllPoints()
		if labelW + LAYOUT.RANGE_GAP + (rangePicker:GetWidth() or 0) <= w then
			rangeLabel:SetPoint("LEFT", rangeBar, "LEFT", 0, 0)
			rangePicker:SetPoint("LEFT", rangeLabel, "RIGHT", LAYOUT.RANGE_GAP, 1)
			return LAYOUT.RANGE_H
		end
		local labelH = math.max(LAYOUT.RANGE_H, rangeLabel:GetStringHeight() or 0)
		local pickerH = math.max(LAYOUT.RANGE_H, rangePicker:GetHeight() or 0)
		rangeLabel:SetPoint("TOPLEFT", rangeBar, "TOPLEFT", 0, 0)
		rangePicker:SetPoint("TOPLEFT", rangeBar, "TOPLEFT", 0, -(labelH + LAYOUT.RANGE_LINE_GAP))
		return labelH + LAYOUT.RANGE_LINE_GAP + pickerH
	end

	-- Lays the whole panel out from the top of the content, block by block, and sets the height of the scroll area. Each
	-- block is placed only when Refresh decided it shows. In Ver subasta the block of rows and the house prices stand side
	-- by side when both fit.
	local function LayoutBlocks(w)
		-- The blocks that may not be shown lose their old anchors: only the ones placed below are anchored.
		statsFrame:ClearAllPoints()
		houseRow:ClearAllPoints()
		local y = LAYOUT.PANEL_PAD
		Place(header, 0, y, w, LAYOUT.ICON_SIZE)
		y = y + LAYOUT.ICON_SIZE + LAYOUT.BLOCK_GAP
		if shownRange then
			local rangeH = LayoutRangeBar(w)
			Place(rangeBar, 0, y, w, rangeH)
			y = y + rangeH + LAYOUT.BLOCK_GAP
		end
		if shownChart then
			-- The prototype's chart keeps its 600 x 200 shape under its axis texts, and is never shorter than CHART_PLOT_H.
			local chartH = math.max(LAYOUT.CHART_PLOT_H, math.floor(w / 3 + 0.5) + LAYOUT.CHART_AXIS_H)
			Place(chart, 0, y, w, chartH)
			y = y + chartH
			if shownMarks then
				y = y + LAYOUT.MARK_TOP_GAP
				Place(legend, 0, y, w, LAYOUT.MARK_H)
				RefreshLegend()
				y = y + LAYOUT.MARK_H
			end
			y = y + LAYOUT.BLOCK_GAP
		end
		if shownRequest then
			local reqH = LayoutRequestRow(w)
			Place(requestRow, 0, y, w, reqH)
			y = y + reqH + LAYOUT.BLOCK_GAP
		end
		local colW = math.floor((w - LAYOUT.BLOCK_GAP) / 2)
		if browseLayout and shownStats and colW >= LAYOUT.BROWSE_COL_MIN_W then
			Place(statsFrame, 0, y, colW)
			local statsH = LayoutStats(colW)
			Place(houseRow, colW + LAYOUT.BLOCK_GAP, y, colW)
			return y + math.max(statsH, LayoutHouseRow(colW)) + LAYOUT.PANEL_PAD
		end
		if shownStats then
			Place(statsFrame, 0, y, w)
			y = y + LayoutStats(w) + LAYOUT.BLOCK_GAP
		end
		Place(houseRow, 0, y, w)
		return y + LayoutHouseRow(w) + LAYOUT.PANEL_PAD
	end

	-- Lays the blocks out at the full width of the panel; when they are taller than it, once more beside the scroll bar.
	Layout = function()
		if not currentItem then
			scrollWrap:UpdateScroll(0)
			return
		end
		local panelW, panelH = panel:GetWidth() or 0, panel:GetHeight() or 0
		local w = math.max(1, (panelW > 0 and panelW or LAYOUT.DEFAULT_PANEL_W) - 2 * LAYOUT.PANEL_PAD)
		local h = LayoutBlocks(w)
		if panelH > 0 and h > panelH then
			h = LayoutBlocks(math.max(1, w - LAYOUT.SCROLL_BAR_W))
		end
		scrollWrap:UpdateScroll(h)
	end

	-- The fonts and the theme change the sizes of every block: the whole panel is laid out again.
	Theme.OnFontsChanged(function() Layout() end)
	if Agio.Theme and Agio.Theme.OnChange then
		Agio.Theme.OnChange(function()
			Layout()
		end)
	end
	panel:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(panel, "sidechart.layout", Layout)
	end)

	-- Sets the house cards' texts for the item: the value of each house, its age line, and which house is current (the open
	-- house, or the own house while the Auction House is closed). The current card reads "now" only while its price is live:
	-- a reading under an hour old (ageSec < LAYOUT.LIVE_AGE_SEC), for every house, the own one included. Any other card, and a
	-- reference without seconds (a whole-day age), shows its age.
	local function UpdateHouseRow(key)
		local PE = Agio.PriceEngine
		local prices = (key and PE and type(PE.GetHousePrices) == "function" and PE.GetHousePrices(key)) or {}
		local current = prices.open or prices.own
		for i = 1, #HOUSES do
			local house = HOUSES[i]
			local cell = houseCells[house]
			local price = prices[house]
			local copper = price and price.copper
			cell.hasPrice = type(copper) == "number" and copper > 0
			cell.current = current ~= nil and current == house
			cell.value:SetText(MoneyOrMissing(copper))
			local live = cell.current and cell.hasPrice
				and type(price.ageSec) == "number" and price.ageSec < LAYOUT.LIVE_AGE_SEC
			-- A house with no price reads "no date" under its "--" (the prototype's ah-house).
			cell.ageText = cell.hasPrice and (SideChart.FormatAge(price, live) or "") or Text("house_no_date")
			cell.age:SetText(cell.ageText)
		end
	end

	-- Fills the rows of the block for the item and the house the block reads (StatsHouseFor). "Cheapest" is filled with
	-- the chart (UpdateCheapest).
	local function UpdateStats(key)
		local PE = Agio.PriceEngine
		local house = StatsHouseFor(key)
		local f = SideChart.FiguresOf(key, house)
		local s = f.stats or {}
		local lowest = nil
		if browseLayout then
			local offers = currentItem and currentItem.offers
			lowest = Positive((type(offers) == "table" and LowestUnitPrice(offers)) or s.lowest)
		end
		SetRow("lowest", lowest and Agio.Money.FormatCompact(lowest) or nil)
		SetRow("usual", Positive(s.typical) and Agio.Money.FormatCompact(s.typical) or nil)

		-- The market's units a day: the house's own figure, else (own house only) the provider's.
		local market, source = Positive(s.salesPerDay), "house"
		if not market then
			local prices = PE and type(PE.GetHousePrices) == "function" and PE.GetHousePrices(key) or {}
			if PE and type(PE.GetDemand) == "function" and (house == nil or house == prices.own) then
				local demand, demandSource = PE.GetDemand(key)
				market, source = Positive(demand), demandSource
			end
		end
		local ownSales, ownSalesCount = nil, 0
		if PE and type(PE.GetOwnSalesPerDay) == "function" then
			ownSales, ownSalesCount = PE.GetOwnSalesPerDay(key)
		end
		local marketText, ownText = RateText(market), RateText(ownSales)
		if marketText then
			SetRow("sales", marketText, ownText and Text("own_sales_after", ownText) or nil)
		else
			SetRow("sales", nil, ownText and Text("own_sales", ownText) or nil)
		end
		SetRow("breakeven", f.breakEven and Agio.Money.FormatCompact(f.breakEven) or nil)
		if type(Agio.Log) == "function" then
			Agio.Log("debug", "ah.sidechart", "demand.resolved", "Side chart sales source resolved", {
				source = marketText and source or "none",
				hasOwnSales = ownSales ~= nil,
				ownSalesCount = ownSalesCount or 0,
			})
		end
		UpdateCheapest()
	end

	-- The request button and its status for the item. The row shows only for an item with no downloaded history of its
	-- own, with Agio Sync active and while its history does not already cover every item.
	local function RefreshRequest(key)
		local allItems = Agio.PriceEngine ~= nil and type(Agio.PriceEngine.IsHistoryAllItems) == "function"
			and Agio.PriceEngine.IsHistoryAllItems() == true
		local hasHistory = Agio.PriceEngine ~= nil and key ~= nil and Agio.PriceEngine.HasPricebookHistory(key) == true
		if not syncOn or allItems or hasHistory or not shownChart then
			requestRow:Hide()
			requestBtn:Hide()
			requestStatus:SetText("")
			requestStatus:Hide()
			shownRequest = false
			return
		end
		requestRow:SetShown(currentItem ~= nil)
		requestBtn:SetShown(currentItem ~= nil)
		shownRequest = currentItem ~= nil
		local requested = Agio.HistoryWanted ~= nil and key ~= nil and Agio.HistoryWanted.IsRequested(key) == true
		Theme.SetButtonActive(requestBtn, requested)
		requestStatus:SetText(requested and Text("chart_request_status") or "")
		requestStatus:SetShown(requested)
	end

	local function ScheduleChartDraw(key, range)
		drawSeq = drawSeq + 1
		local mySeq = drawSeq
		local function Commit()
			if mySeq ~= drawSeq then
				return
			end
			if not key or not Agio.PriceEngine then
				chart:SetData({})
				SetMarksShown(false)
				Layout()
				return
			end
			if Agio.PriceEngine.EnsureHistory then
				Agio.PriceEngine.EnsureHistory("chart.series")
			elseif Agio.HistoryStore and Agio.HistoryStore.Ensure then
				Agio.HistoryStore.Ensure("chart.series")
			end
			if mySeq ~= drawSeq then
				return
			end
			local series = Agio.PriceEngine.GetSeries(key, range)
			local longTermRef = nil
			if DAILY_RANGES[range] and #series >= 2 then
				-- Daily ranges: each day without a stored longTerm gets the 60-day median, read from the 90D series.
				local ninety = (range == "90D") and series or Agio.PriceEngine.GetSeries(key, "90D")
				series = WithDailyMedians(series, ninety)
			else
				local ltCount = 0
				for i = 1, #series do
					local v = series[i].longTerm
					if type(v) == "number" and v > 0 then
						ltCount = ltCount + 1
					end
				end
				if ltCount < 2 then
					if #series >= 2 then
						series = WithMovingAverage(series)
					else
						local pe = Agio.PriceEngine.GetPrice(key)
						if pe and type(pe.longTerm) == "number" and pe.longTerm > 0 then
							longTermRef = pe.longTerm
						end
					end
				end
			end
			-- The identity is the item alone: a period change of the same item redraws it complete, it does not replay the reveal.
			chart:SetData(AxisSeries(series, range), nil, { longTermRef = longTermRef, identity = tostring(key) })
			if chart.SetVisibleSeries then
				chart:SetVisibleSeries(visibleSeries)
			end
			SetMarksShown(chart:HasHistory() == true)
			bestTime = Agio.PriceEngine.GetBestTime and Agio.PriceEngine.GetBestTime(key) or nil
			UpdateCheapest()
			Layout()
		end
		if _G.C_Timer and _G.C_Timer.After then
			_G.C_Timer.After(0, function()
				Agio.SafeCall("ah.chart", "draw.deferred", Commit)
			end)
		else
			Commit()
		end
	end

	-- The period picker follows the downloaded history: a range longer than priceDownload.historyRange is marked
	-- "Sin historial" in the menu. When the current range is no longer downloaded, the chart moves to the longest one
	-- that is.
	local function UpdateRangePicker()
		local pd = Agio.Config.Get("priceDownload")
		local setting = type(pd) == "table" and pd.historyRange or "none"
		local noHistory = Text("range_no_history")
		for i = 1, #rangeItems do
			local it = rangeItems[i]
			if Agio.PriceDownload.RangeDownloaded(setting, it.id) then
				it.key = nil
			else
				it.key = noHistory
			end
		end
		if not Agio.PriceDownload.RangeDownloaded(setting, currentRange) then
			for i = #RANGES, 1, -1 do
				if Agio.PriceDownload.RangeDownloaded(setting, RANGES[i]) then
					currentRange = RANGES[i]
					break
				end
			end
		end
		if rangePicker then
			rangePicker:SetValue(currentRange)
		end
	end

	-- Draws the panel for the item shown (or its empty state) and lays it out again.
	function Refresh()
		syncOn = Agio.Sync ~= nil and Agio.Sync.IsPresent() == true
		if not currentItem then
			drawSeq = drawSeq + 1
			modeNeutral = false
			shownRange, shownChart, shownStats, shownRequest = false, false, false, false
			bestTime, bestTimeKey = nil, nil
			iconTex:SetTexture(nil)
			itemName:SetText("")
			chart:SetData({})
			header:Hide()
			rangeBar:Hide()
			SetMarksShown(false)
			chart:Hide()
			houseRow:Hide()
			statsFrame:Hide()
			scrollWrap:Hide()
			requestRow:Hide()
			requestBtn:Hide()
			requestStatus:SetText("")
			requestStatus:Hide()
			-- The panel itself stays shown (its tab decides that): only the empty-state message is drawn in it.
			emptyLbl:SetText(Text("chart_pick_item"))
			emptyLbl:Show()
			emptyIcon:Show()
			Layout()
			return
		end
		emptyLbl:Hide()
		emptyIcon:Hide()
		scrollWrap:Show()
		if hostAllowed then
			panel:Show()
		end
		header:Show()
		iconBox:Show()
		-- There is no price history of the neutral house: its panel has no chart, period or marks. Ver subasta is never
		-- neutral (no house is open).
		local neutral = SideChart.IsNeutralMode()
		modeNeutral = neutral
		local chartShown = (not neutral) or browseLayout
		shownChart = chartShown
		shownRange = chartShown
		rangeBar:SetShown(chartShown)
		-- While a chart is shown the marks keep their state until its data is drawn.
		if not chartShown then
			SetMarksShown(false)
		end
		chart:SetShown(chartShown)
		houseRow:SetShown(true)
		local r, g, b = Theme.QualityColor(currentItem.quality)
		ApplyItemIcon(iconTex, currentItem)
		Theme.PaintItemIcon(iconBox, currentItem.quality)
		itemName:SetText(currentItem.name or "")
		itemName:SetTextColor(r, g, b, 1)

		local key = CurrentKey()
		if key ~= bestTimeKey or not chartShown then
			bestTime, bestTimeKey = nil, key
		end
		RefreshRequest(key)
		UpdateRangePicker()
		UpdateHouseRow(key)
		UpdateStats(key)
		if chartShown then
			ScheduleChartDraw(key, currentRange)
		end
		Layout()
	end

	-- Agio Sync goes away or comes back: the panel is drawn again while an item is shown.
	local function SetSyncOn(on)
		if on == syncOn then
			return
		end
		syncOn = on
		if currentItem then
			Refresh()
		end
	end

	-- The host window (its tab) decides whether the panel is visible at all. The panel shows its empty state while allowed
	-- and stays hidden while not, so a later Refresh never draws it over a tab that does not show the columns.
	---@param allowed boolean|nil nil counts as allowed
	function panel:SetHostAllowed(allowed)
		local previous = hostAllowed
		hostAllowed = (allowed ~= false)
		if previous ~= hostAllowed and type(Agio.Log) == "function" then
			Agio.Log("debug", "ah.sidechart", "host.allowed", "Side chart host visibility changed", { allowed = hostAllowed })
		end
		panel:SetShown(hostAllowed)
	end

	--- Browse mode (Ver subasta) on or off, set by the window before its controls are drawn: the current minimum is the
	--- first row, and the block and the house prices stand side by side when both fit. The panel is drawn again at once.
	---@param on boolean
	function panel:SetBrowseLayout(on)
		local want = on == true
		if want == browseLayout then
			return
		end
		browseLayout = want
		Refresh()
	end

	function panel:HasItem()
		return currentItem ~= nil
	end

	--- The header icon texture (the tests assert the applied texture on it).
	---@return Texture
	function panel:GetIconTexture()
		return iconTex
	end

	--- The request row, its button and its status text (the smoke checks their sizes at the largest text scale).
	---@return Frame, Button, FontString
	function panel:GetRequestControls()
		return requestRow, requestBtn, requestStatus
	end

	--- The chart period minimal picker and its menu items (id, label, key mark when not downloaded).
	---@return Button|nil, table
	function panel:GetRangePicker()
		return rangePicker, rangeItems
	end

	-- The open house changes with the window: AUCTION_HOUSE_SHOW and AUCTION_HOUSE_CLOSED (the core's listeners run first, in
	-- their load order) switch the mode and re-read the house row at once.
	local function OnHouseChanged()
		if currentItem then
			Refresh()
		end
	end
	if Agio.Events and Agio.Events.RegisterWoWEvent then
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", OnHouseChanged)
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", OnHouseChanged)
	end

	-- Agio Sync goes away or comes back while the panel is open: the house section is hidden or shown at once, and the panel is
	-- laid out again (no gap is left for it).
	Agio.Sync.OnFeatureChange("house_row", function(present)
		SetSyncOn(present == true)
	end)

	-- Hourly samples are stored when the Auction House closes: the open chart reloads them from the saved samples.
	if Agio.Events and Agio.Events.On and Agio.HistoryStore then
		Agio.Events.On(Agio.HistoryStore.CHANGED_EVENT, function()
			if currentItem then
				Refresh()
			end
		end)
	end

	-- The price download preference changes (Data page): the range buttons and the open chart follow it at once.
	if Agio.Events and Agio.Events.On then
		local configEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED) or "CONFIG_CHANGED"
		Agio.Events.On(configEvent, function(key)
			if key == "priceDownload" and currentItem then
				Refresh()
			end
		end)
	end

	-- The readings of a house changed (HOUSE_PRICES_UPDATED: a browse, a search answer, R, a Full Scan or a live minimum; keys
	-- nil means every item of the house). Only the house cards are read again for the item shown, and the stats boxes too when
	-- they read that house. The chart is not redrawn.
	local function ItemListed(keys, key)
		for i = 1, #keys do
			if keys[i] == key then
				return true
			end
		end
		return false
	end

	local function OnHousePricesUpdated(payload)
		Agio.SafeCall("ah.sidechart", "housePrices.refresh", function()
			if type(payload) ~= "table" or not currentItem then
				return
			end
			local key = CurrentKey()
			if not key then
				return
			end
			if type(payload.keys) == "table" and not ItemListed(payload.keys, key) then
				return
			end
			UpdateHouseRow(key)
			if payload.house == StatsHouseFor(key) then
				UpdateStats(key)
			end
			Layout()
		end)
	end
	if Agio.Events and Agio.Events.On then
		local eventName = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED)
			or "HOUSE_PRICES_UPDATED"
		Agio.Events.On(eventName, OnHousePricesUpdated)
		-- The open house changed: the minimum and the figures are read in the house now open.
		Agio.Events.On("AH_HOUSE_CHANGED", function()
			Refresh()
		end)
	end

	--- The house cards: their cells by house (value, age line, current flag, layout) and the height of the row.
	---@return table cells, number height
	function panel:GetHouseRow()
		return houseCells, houseRowH
	end

	--- The compact house rows ({ block, rows by house }), or nil while the three cards show every price whole.
	---@return table|nil
	function panel:GetHouseList()
		return houseList and houseList.block:IsShown() and houseList or nil
	end

	--- The rows of the block by id (lowest, usual, sales, breakeven, cheapest): frame, label, value, extra, shown, top and
	--- height inside the block.
	---@return table
	function panel:GetRows()
		return rows
	end

	--- The chart's marks in draw order: { btn, sw, seriesKey }.
	---@return table[]
	function panel:GetMarks()
		return legendItems
	end

	--- What the panel shows now: the neutral mode (no chart), the block of rows and the chart with its marks and period. The
	--- house prices are shown in every mode.
	---@return table
	function panel:GetModeState()
		return {
			neutral = modeNeutral,
			stats = shownStats,
			chart = shownChart,
			legend = shownMarks,
			range = shownChart,
			houseRow = currentItem ~= nil,
		}
	end

	function panel:SetItem(item)
		currentItem = item
		local key = CurrentKey()
		if key and Agio.HistoryWanted then
			Agio.HistoryWanted.MarkViewed(key)
		end
		Refresh()
	end

	function panel:Refresh()
		Refresh()
	end

	-- The zones of the guided tour (Agio.Tour, UI/Tours/*.lua of the windows that show this panel): the frames of its parts,
	-- read only. A tour lights them and never changes them; a zone that is not drawn now is hidden, and its step is skipped.
	panel.tourParts = {
		header = header,
		houses = houseRow,
		range = rangeBar,
		chart = chart,
		legend = legend,
		stats = statsFrame,
	}

	Refresh()
	return panel
end
