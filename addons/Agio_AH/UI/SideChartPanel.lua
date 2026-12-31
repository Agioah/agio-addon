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
		chart_npc_none = { es = "NPC: —", en = "NPC: —" },
		chart_request_btn = { es = "Pedir historial", en = "Request history" },
		metric_hist_market = { es = "HISTÓRICO", en = "HISTORICAL" },
		metric_demand_day = { es = "VENTAS/DÍA", en = "SALES/DAY" },
		metric_demand_hour = { es = "VENTAS/H", en = "SALES/H" },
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
		chart_npc_sell = { es = "NPC Venta: %s", en = "NPC sale: %s" },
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
		stat_median14 = { es = "Mediana 14 d", en = "14-day median" },
		stat_median60 = { es = "Mediana 60 d", en = "60-day median" },
		stat_recent = { es = "Últimas 3 h", en = "Last 3 hours" },
		stat_sales = { es = "Ventas/día", en = "Sales/day" },
		stat_own_sales = { es = "Tus ventas/día", en = "Your sales/day" },
		stat_no_sales_data = { es = "Sin datos de ventas", en = "No sales data" },
		best_time_title = { es = "MEJOR MOMENTO", en = "BEST TIME" },
		best_time_buy_label = { es = "Comprar:", en = "Buy:" },
		best_time_sell_label = { es = "Vender:", en = "Sell:" },
		best_time_hours = { es = "%02d–%02d h", en = "%02d–%02d h" },
		best_time_need_days = {
			es = "Días: faltan datos (%d/%d d)",
			en = "Weekdays: need more data (%d/%d d)",
		},
		best_time_need_hours = {
			es = "Horas: faltan datos (%d/%d d)",
			en = "Hours: need more data (%d/%d d)",
		},
		best_time_flat_days = {
			es = "Días: sin diferencia clara",
			en = "Weekdays: no clear difference",
		},
		best_time_flat_hours = {
			es = "Horas: sin diferencia clara",
			en = "Hours: no clear difference",
		},
		wday_1 = { es = "domingo", en = "Sunday" },
		wday_2 = { es = "lunes", en = "Monday" },
		wday_3 = { es = "martes", en = "Tuesday" },
		wday_4 = { es = "miércoles", en = "Wednesday" },
		wday_5 = { es = "jueves", en = "Thursday" },
		wday_6 = { es = "viernes", en = "Friday" },
		wday_7 = { es = "sábado", en = "Saturday" },
		stat_listings = { es = "Subastas", en = "Listings" },
		stat_as_of = { es = "Fecha del dato", en = "Data date" },
		stat_net = { es = "Neto tras %d%%", en = "Net after %d%%" },
		stat_breakeven = { es = "Equilibrio", en = "Break-even" },
		house_title = { es = "Precio por casa", en = "House prices" },
		house_sync_badge = { es = "SYNC", en = "SYNC" },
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

-- The geometry of the prototype's side panel (design/prototype/app.css: .aside, .ah-pp, .ah-house, .ah-stat, .kpi, .badge.sync,
-- .ico.lg2; 1 CSS px = 1 px). The content scrolls vertically when it is taller than the panel, as the prototype's aside does.
local PANEL_PAD = 16 -- the inset of the content on every side (.aside .in)
local DEFAULT_PANEL_W = 280 -- the width of the aside, used while the frame has no size yet
local SCROLL_BAR_W = 6 -- the scroll bar at the right edge of the panel; while it shows, the content is that much narrower
local SCROLL_WHEEL_STEP = 24
local BLOCK_GAP = 12 -- between the blocks of the panel (.ah-pp and .ah-ppx gap)
local ICON_SIZE = 40 -- the framed item icon (.ico.lg2)
local RANGE_H = 18
local CHART_PLOT_H = 150 -- the least height of the price chart, with its axis texts (ah.js: h 150)
local CHART_AXIS_H = 20 -- the line of its axis texts
local LEGEND_H = 22
local LEGEND_TOP_GAP = 12
local LEGEND_GAP = 6 -- between two legend entries and between two lines of them (.ah-leg)
local LEGEND_PAD_X = 6 -- the inner padding of an entry on each side (.ah-leg button)
local LEGEND_SW_W = 12 -- the colour mark of a series (.ah-sw)
local LEGEND_SW_H = 3
local HELP_SIZE = 11 -- the legend explanation (.ah-help)
local REQUEST_H = 24 -- the small button row (.bt.sm)
local REQUEST_BUTTON_MIN_WIDTH = 72
local REQUEST_ICON = 14 -- the download icon of the request button
local REQUEST_ICON_GAP = 6
local REQUEST_PAD_X = 10
local REQUEST_TEXT_PAD = 20 -- the text padding of a small button (Theme.Button)
local TITLE_GAP = 12 -- between the section title row and the houses
local BADGE_H = 17
local BADGE_PAD_X = 7 -- the badge's inner padding (.badge)
local HOUSE_DOT = 8 -- the house colour dot (.ah-dot)
local HOUSE_NAME_LINE = 13.5 -- the line heights of a house card (10 px and 12 px texts at 1.35)
local HOUSE_VALUE_LINE = 16.2
local HOUSE_PAD_X = 7 -- the house card padding and its border (.ah-house)
local HOUSE_PAD_Y = 5
local HOUSE_CELL_GAP = 4 -- between the three house cards (grid gap 4px)
local HOUSE_NAME_GAP = 6 -- between the dot and the house name
local STAT_LINE = 16.8 -- the line height of a stats row (.ah-stat, 12 px at 1.4)
local STAT_PAD_X = 11 -- the stats box padding and its border (.ah-stats)
local STAT_PAD_Y = 5
local ROW_PAD = 2 -- the padding above and below a stats row (.ah-stat)
local CARD_ROW_GAP = 1 -- the rule line between two stats rows (1 px border)
local FIRST_CARD_ROWS = 8 -- the first stats box holds the market figures (plus your sales/day); the second the net and the break-even
local STAT_ROW_COUNT = 10 -- the stats of the open house: 8 figures, then the 2 figures of the cut
local METRIC_GAP = 4
local METRIC_H = 40
local METRIC_PAD_X = 7
local METRIC_LABEL_Y = 11 -- the middle of the label and of the value, from the top of the tile
local METRIC_VALUE_Y = 27
-- Browse mode (Ver subasta): the lower block is three columns (house prices, metrics and NPC line, then the two stat boxes), 12 px
-- apart, the first one 1.3 parts of the three (the prototype's .ah-ppx grid 1.3fr 1fr 1fr).
local BROWSE_COL1_SHARE = 1.3 / 3.3
local LIVE_AGE_SEC = 3600 -- a current house's price younger than this reads "now"
-- The geometry above in one table: Create reads it as LAYOUT.NAME (one upvalue, not one per constant).
local LAYOUT = {
	PANEL_PAD = PANEL_PAD,
	DEFAULT_PANEL_W = DEFAULT_PANEL_W,
	SCROLL_BAR_W = SCROLL_BAR_W,
	SCROLL_WHEEL_STEP = SCROLL_WHEEL_STEP,
	BLOCK_GAP = BLOCK_GAP,
	ICON_SIZE = ICON_SIZE,
	RANGE_H = RANGE_H,
	CHART_PLOT_H = CHART_PLOT_H,
	CHART_AXIS_H = CHART_AXIS_H,
	LEGEND_H = LEGEND_H,
	LEGEND_TOP_GAP = LEGEND_TOP_GAP,
	LEGEND_GAP = LEGEND_GAP,
	LEGEND_PAD_X = LEGEND_PAD_X,
	LEGEND_SW_W = LEGEND_SW_W,
	LEGEND_SW_H = LEGEND_SW_H,
	HELP_SIZE = HELP_SIZE,
	REQUEST_H = REQUEST_H,
	REQUEST_BUTTON_MIN_WIDTH = REQUEST_BUTTON_MIN_WIDTH,
	REQUEST_ICON = REQUEST_ICON,
	REQUEST_ICON_GAP = REQUEST_ICON_GAP,
	REQUEST_PAD_X = REQUEST_PAD_X,
	REQUEST_TEXT_PAD = REQUEST_TEXT_PAD,
	TITLE_GAP = TITLE_GAP,
	BADGE_H = BADGE_H,
	BADGE_PAD_X = BADGE_PAD_X,
	HOUSE_DOT = HOUSE_DOT,
	HOUSE_NAME_LINE = HOUSE_NAME_LINE,
	HOUSE_VALUE_LINE = HOUSE_VALUE_LINE,
	HOUSE_PAD_X = HOUSE_PAD_X,
	HOUSE_PAD_Y = HOUSE_PAD_Y,
	HOUSE_CELL_GAP = HOUSE_CELL_GAP,
	HOUSE_NAME_GAP = HOUSE_NAME_GAP,
	STAT_LINE = STAT_LINE,
	STAT_PAD_X = STAT_PAD_X,
	STAT_PAD_Y = STAT_PAD_Y,
	ROW_PAD = ROW_PAD,
	CARD_ROW_GAP = CARD_ROW_GAP,
	FIRST_CARD_ROWS = FIRST_CARD_ROWS,
	STAT_ROW_COUNT = STAT_ROW_COUNT,
	METRIC_GAP = METRIC_GAP,
	METRIC_H = METRIC_H,
	METRIC_PAD_X = METRIC_PAD_X,
	METRIC_LABEL_Y = METRIC_LABEL_Y,
	METRIC_VALUE_Y = METRIC_VALUE_Y,
	BROWSE_COL1_SHARE = BROWSE_COL1_SHARE,
	LIVE_AGE_SEC = LIVE_AGE_SEC,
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

local function CountOrMissing(n)
	if type(n) == "number" and n > 0 then
		return string.format("%d", math.floor(n))
	end
	return MISSING
end

local function RateOrMissing(n)
	if type(n) == "number" and n > 0 then
		-- A rate of ten or more reads as a whole number; a low one keeps its decimal.
		return string.format(n >= 10 and "%.0f" or "%.1f", n)
	end
	return MISSING
end

-- The date of the data: asOfDay is a day number (days since the epoch), shown in the short local format of the language
-- (the "date_short" key: day/month in Spanish, month/day in English), at noon to keep the day.
local function DateOrMissing(day)
	if type(day) == "number" and day > 0 then
		return date(Text("date_short"), math.floor(day) * 86400 + 43200)
	end
	return MISSING
end

--- The figures of one house for one item (the stats block): the market stats of the house file, the net of its reference
--- price (PriceEngine.GetHouseReference: typical, else lowest) after that house's cut, and the break-even of the own house's
--- reference price (PriceEngine.GetReference: the own house's latest price, the market when there is no lowest). A house the
--- market data does not have shows the player's own last reading of it. No house gives no stats, never an invented figure.
---@param key string the item key
---@param house string|nil "horde" | "alliance" | "neutral"
---@return table { stats: table|nil, pct: number, net: number|nil, breakEven: number|nil }
function SideChart.FiguresOf(key, house)
	local PE = Agio.PriceEngine
	local stats = nil
	local base = nil
	if house ~= nil then
		stats = PE and type(PE.GetHouseStats) == "function" and PE.GetHouseStats(key, house) or nil
		base = PE and type(PE.GetHouseReference) == "function" and PE.GetHouseReference(key, house) or nil
		if stats == nil and PE and type(PE.GetHouseQuote) == "function" then
			local quote = PE.GetHouseQuote(key, house)
			if quote and quote.lowest then
				base = quote.lowest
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
		pct = pct,
		net = (type(base) == "number" and base > 0) and Agio.Money.NetAfterCut(base, pct) or nil,
		breakEven = (type(ownCopper) == "number" and ownCopper > 0) and Agio.Money.BreakEven(ownCopper, pct) or nil,
	}
end

--- The figures of the neutral house for one item (see FiguresOf).
---@param key string the item key
---@return table
function SideChart.NeutralFigures(key)
	return SideChart.FiguresOf(key, NEUTRAL_HOUSE)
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
---@field tourParts table<string, Frame> the frames of the guided tour's zones: header, houses, range, chart, legend, stats, metrics
---@field SetHostAllowed fun(self: AHSideChartPanel, allowed: boolean|nil)
---@field SetBrowseLayout fun(self: AHSideChartPanel, on: boolean)
---@field HasItem fun(self: AHSideChartPanel): boolean
---@field GetIconTexture fun(self: AHSideChartPanel): Texture
---@field GetRequestControls fun(self: AHSideChartPanel): Frame, Button, FontString
---@field GetRangePicker fun(self: AHSideChartPanel): Button|nil, table
---@field ChooseRangeForTests fun(self: AHSideChartPanel, id: string)
---@field GetHouseRow fun(self: AHSideChartPanel): table, number
---@field GetStatsBlock fun(self: AHSideChartPanel): table, table
---@field GetModeState fun(self: AHSideChartPanel): table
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

-- The house the stats block reads: the neutral house while it is the open one, else the house the price row marks as current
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
	local shownStatsSlot = false
	local shownStatsColumn = false
	local shownRequest = false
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
		rangePicker:SetPoint("LEFT", rangeLabel, "RIGHT", 6, 1)
	end
	---@param id string
	function panel:ChooseRangeForTests(id)
		ChooseRange(id)
	end

	local chart = Agio.UI.ChartWidget.Create(content, { plain = true })

	-- The legend under the chart: one clickable entry per drawn line (the colours of the series) and a short explanation.
	local legend = CreateFrame("Frame", nil, content)
	legend:SetHeight(LAYOUT.LEGEND_H)

	local visibleSeries = { lowest = true, typical = true, longTerm = true }
	local legendItems = {}
	local RefreshLegend
	local function AddLegendItem(labelKey, seriesKey, colorFn)
		local btn = CreateFrame("Button", nil, legend)
		btn:SetHeight(LAYOUT.LEGEND_H)
		local sw = btn:CreateTexture(nil, "OVERLAY")
		sw:SetSize(LAYOUT.LEGEND_SW_W, LAYOUT.LEGEND_SW_H)
		sw:SetPoint("LEFT", btn, "LEFT", LAYOUT.LEGEND_PAD_X, 0)
		local lbl = Theme.CreateText(btn, "small", "dim")
		lbl:SetWordWrap(false)
		lbl:SetPoint("LEFT", sw, "RIGHT", 6, 0)
		btn:SetScript("OnClick", function()
			visibleSeries[seriesKey] = not visibleSeries[seriesKey]
			if chart.SetVisibleSeries then
				chart:SetVisibleSeries(visibleSeries)
			end
			if RefreshLegend then
				RefreshLegend()
			end
		end)
		legendItems[#legendItems + 1] = { btn = btn, sw = sw, lbl = lbl, key = labelKey, seriesKey = seriesKey, color = colorFn }
	end
	AddLegendItem("chart_min", "lowest", function() local r, g, b = Theme.Get("good"); return r, g, b, 1 end)
	AddLegendItem("chart_market", "typical", function() local r, g, b = Theme.Get("acc"); return r, g, b, 1 end)
	AddLegendItem("chart_long_term", "longTerm", function() local r, g, b = Theme.Get("hist"); return r, g, b, 1 end)

	-- Places the entries from left to right, on a new line when one does not fit in the legend's width. The height of the
	-- legend follows its lines.
	RefreshLegend = function()
		local width = legend:GetWidth() or 0
		local x, y = 0, 0
		for i = 1, #legendItems do
			local it = legendItems[i]
			local r, g, b, a = it.color()
			Agio.Theme.Color(it.sw, "series", r, g, b, a or 1)
			it.lbl:SetText(Agio.Strings.T("core", it.key))
			local itemW = 2 * LAYOUT.LEGEND_PAD_X + LAYOUT.LEGEND_SW_W + 6 + (it.lbl:GetStringWidth() or 40)
			if x > 0 and width > 1 and x + itemW > width then
				x = 0
				y = y + LAYOUT.LEGEND_H + LAYOUT.LEGEND_GAP
			end
			it.btn:ClearAllPoints()
			it.btn:SetSize(itemW, LAYOUT.LEGEND_H)
			it.btn:SetPoint("TOPLEFT", legend, "TOPLEFT", x, -y)
			it.btn:SetAlpha((visibleSeries[it.seriesKey] ~= false) and 1 or 0.35)
			x = x + itemW + LAYOUT.LEGEND_GAP
		end
		legend:SetHeight(y + LAYOUT.LEGEND_H)
		return y + LAYOUT.LEGEND_H
	end
	RefreshLegend()
	if Theme.OnChange then
		Theme.OnChange(RefreshLegend)
	end

	-- Best time to buy and sell (#217): inset box right under the legend, shown while the chart is shown.
	local bestTimeBox = CreateFrame("Frame", nil, content)
	Theme.Paint(bestTimeBox, "inset")
	local bestTimeTitle = Theme.CreateText(bestTimeBox, "caps", "muted")
	bestTimeTitle:SetPoint("TOPLEFT", bestTimeBox, "TOPLEFT", 10, -7)
	bestTimeTitle:SetWordWrap(false)
	Theme.Text.SetComposed(bestTimeTitle, function() return Theme.Text.Caps(Text("best_time_title")) end)
	local bestTimeRows = {}
	for i = 1, 3 do
		local lbl = Theme.CreateText(bestTimeBox, "small", "muted")
		lbl:SetJustifyH("LEFT")
		lbl:SetWordWrap(false)
		local detail = Theme.CreateText(bestTimeBox, "small", "text")
		detail:SetJustifyH("LEFT")
		detail:SetWordWrap(false)
		local val = Theme.CreateText(bestTimeBox, "small", "good")
		val:SetJustifyH("RIGHT")
		val:SetWordWrap(false)
		local rule = bestTimeBox:CreateTexture(nil, "OVERLAY")
		rule:SetHeight(1)
		local ruleTok = Theme.Token("rule")
		Theme.Color(rule, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)
		rule:Hide()
		bestTimeRows[i] = { label = lbl, detail = detail, value = val, rule = rule }
	end
	local shownBestTimeRows = 0
	local function LayoutBestTime(w)
		local y = 24
		for i = 1, 3 do
			local r = bestTimeRows[i]
			if i <= shownBestTimeRows then
				r.label:ClearAllPoints()
				r.label:SetPoint("TOPLEFT", bestTimeBox, "TOPLEFT", 10, -y)
				r.value:ClearAllPoints()
				r.value:SetPoint("TOPRIGHT", bestTimeBox, "TOPRIGHT", -10, -y)
				r.detail:ClearAllPoints()
				if r.hasDetail then
					r.detail:SetPoint("LEFT", r.label, "RIGHT", 4, 0)
					r.detail:SetPoint("RIGHT", r.value, "LEFT", -8, 0)
					r.detail:Show()
				else
					r.label:SetPoint("RIGHT", r.value, "LEFT", -8, 0)
					r.detail:Hide()
				end
				r.label:Show()
				r.value:Show()
				y = y + 18
				if i < shownBestTimeRows then
					r.rule:ClearAllPoints()
					r.rule:SetPoint("TOPLEFT", bestTimeBox, "TOPLEFT", 10, -(y - 3))
					r.rule:SetPoint("TOPRIGHT", bestTimeBox, "TOPRIGHT", -10, -(y - 3))
					r.rule:Show()
				else
					r.rule:Hide()
				end
			else
				r.label:Hide()
				r.detail:Hide()
				r.value:Hide()
				r.rule:Hide()
			end
		end
		local h = y + 4
		bestTimeBox:SetSize(math.max(1, w), h)
		return h
	end
	local function UpdateBestTime(bt)
		if type(bt) ~= "table" then
			shownBestTimeRows = 0
			bestTimeBox:Hide()
			return
		end
		local lines = {}
		if bt.hasDays then
			lines[#lines + 1] = {
				label = Text("best_time_buy_label"),
				detail = Text("wday_" .. tostring(bt.buyDay)),
				value = string.format("%+d %%", bt.buyDayPct or 0),
				tone = "good",
			}
		elseif bt.daysFlat then
			lines[#lines + 1] = {
				label = Text("best_time_flat_days"),
				detail = nil,
				value = "",
				tone = "muted",
			}
		else
			lines[#lines + 1] = {
				label = Text("best_time_need_days", bt.dayCount or 0, bt.minDays or 14),
				detail = nil,
				value = "",
				tone = "muted",
			}
		end
		if bt.hasHours then
			local startH = (bt.buyBucket or 0) * 6
			lines[#lines + 1] = {
				label = Text("best_time_buy_label"),
				detail = Text("best_time_hours", startH, startH + 6),
				value = string.format("%+d %%", bt.buyBucketPct or 0),
				tone = "good",
			}
		elseif bt.hoursFlat then
			lines[#lines + 1] = {
				label = Text("best_time_flat_hours"),
				detail = nil,
				value = "",
				tone = "muted",
			}
		else
			lines[#lines + 1] = {
				label = Text("best_time_need_hours", bt.hourDayCount or 0, bt.minHourDays or 3),
				detail = nil,
				value = "",
				tone = "muted",
			}
		end
		if bt.hasDays then
			lines[#lines + 1] = {
				label = Text("best_time_sell_label"),
				detail = Text("wday_" .. tostring(bt.sellDay)),
				value = string.format("%+d %%", bt.sellDayPct or 0),
				tone = "good",
			}
		end
		shownBestTimeRows = math.min(3, #lines)
		for i = 1, shownBestTimeRows do
			local row = bestTimeRows[i]
			row.label:SetText(lines[i].label)
			row.hasDetail = lines[i].detail ~= nil
			row.detail:SetText(lines[i].detail or "")
			row.value:SetText(lines[i].value)
			Theme.Text.Apply(row.value, lines[i].tone, 11)
		end
		bestTimeBox:Show()
	end
	bestTimeBox:Hide()

	-- The section title of the house prices, with the SYNC badge (the prototype's .lb and .badge.sync).
	local titleRow = CreateFrame("Button", nil, content)
	local houseTitle = Theme.CreateText(titleRow, "caps", "muted")
	houseTitle:SetJustifyH("LEFT")
	houseTitle:SetWordWrap(false)
	Theme.Text.SetComposed(houseTitle, function() return Theme.Text.Caps(Text("house_title")) end)

	local badge = CreateFrame("Frame", nil, titleRow)
	local badgeText = Theme.CreateText(badge, "header", "info")
	badgeText:SetPoint("CENTER", badge, "CENTER", 0, 0)
	badgeText:SetWordWrap(false)
	badgeText:SetText(Text("house_sync_badge"))
	Theme.Paint(badge, "badge.sync", {})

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

	-- The stats block: two boxes of label and value rows (the prototype's .pn.ah-stats). The first holds the market figures, the
	-- second the net after the house's cut and the break-even. The block sits where the chart is while the neutral house is
	-- open, and under the house prices otherwise. In browse mode the two boxes stand side by side.
	local statsFrame = CreateFrame("Frame", nil, content)
	local statCards = {}
	for c = 1, 2 do
		local card = CreateFrame("Frame", nil, statsFrame)
		Theme.Paint(card, "panel")
		statCards[c] = card
	end
	local statRows = {}
	for i = 1, LAYOUT.STAT_ROW_COUNT do
		local card = (i <= LAYOUT.FIRST_CARD_ROWS) and statCards[1] or statCards[2]
		local lbl = Theme.CreateText(card, "small", "muted")
		lbl:SetJustifyH("LEFT")
		lbl:SetWordWrap(true)
		local val = Theme.CreateText(card, "small", "text")
		val:SetJustifyH("RIGHT")
		val:SetWordWrap(true)
		local rule = card:CreateTexture(nil, "OVERLAY")
		rule:SetHeight(LAYOUT.CARD_ROW_GAP)
		local ruleTok = Agio.Theme.Token("rule")
		Agio.Theme.Color(rule, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)
		statRows[i] = { card = card, label = lbl, value = val, rule = rule, top = 0, height = 0 }
	end

	-- The NPC line under the metric tiles (the prototype's .m 12 px line).
	local npcLine = Theme.CreateText(content, "small", "muted")
	npcLine:SetJustifyH("LEFT")
	npcLine:SetWordWrap(false)
	npcLine:SetText(Text("chart_npc_none"))

	-- The three metric tiles (the prototype's .ah-metrics .kpi): the label, then the value.
	local metricsFrame = CreateFrame("Frame", nil, content)
	---@class AgioSideMetricCard: Frame
	---@field _lbl FontString
	---@field _val FontString
	local function CreateMetricCard(labelTxt)
		local c = CreateFrame("Frame", nil, metricsFrame) --[[@as AgioSideMetricCard]]
		Theme.Paint(c, "kpi")
		local lbl = Theme.CreateText(c, "tiny_caps", "muted")
		lbl:SetPoint("LEFT", c, "TOPLEFT", LAYOUT.METRIC_PAD_X, -LAYOUT.METRIC_LABEL_Y)
		lbl:SetWordWrap(false)
		lbl:SetText(labelTxt)
		c._lbl = lbl
		local val = Theme.CreateText(c, "small_strong", "text")
		val:SetPoint("LEFT", c, "TOPLEFT", LAYOUT.METRIC_PAD_X, -LAYOUT.METRIC_VALUE_Y)
		val:SetPoint("RIGHT", c, "TOPRIGHT", -LAYOUT.METRIC_PAD_X, -LAYOUT.METRIC_VALUE_Y)
		val:SetJustifyH("LEFT")
		val:SetWordWrap(false)
		c._val = val
		return c
	end

	local cardHistMkt = CreateMetricCard(Agio.Strings.T("ah", "metric_hist_market"))
	local cardDemDay = CreateMetricCard(Agio.Strings.T("ah", "metric_demand_day"))
	local cardDemHour = CreateMetricCard(Agio.Strings.T("ah", "metric_demand_hour"))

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
	local requestStatus = Theme.CreateText(requestRow, "dim", LAYOUT.HELP_SIZE)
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

	-- Lays out the house cards at width w for the current font sizes: equal cards, each as tall as its lines measure, the value
	-- and the age line under the name. Returns the height of the row.
	local function LayoutHouseRow(w)
		local cellW = math.max(1, (w - (#HOUSES - 1) * LAYOUT.HOUSE_CELL_GAP) / #HOUSES)
		local inner = math.max(1, cellW - 2 * LAYOUT.HOUSE_PAD_X)
		local tallest = 0
		for i = 1, #HOUSES do
			local house = HOUSES[i]
			local cell = houseCells[house]
			local color = Theme.Token(HOUSE_TOKEN[house]) or FALLBACK_COLOR
			local alpha = (color[4] or 1) * (cell.hasPrice and 1 or 0.35)
			cell.dot:SetVertexColor(color[1], color[2], color[3], alpha)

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

	-- Lays out the stats boxes in statsFrame at width w: one column of two boxes, or the two side by side in browse mode. Each
	-- row is a label on the left and a value on the right, its height the taller of the two, and a rule line between two rows.
	-- Returns the height of the block.
	local function LayoutStats(w)
		local cardW = w
		if browseLayout then
			cardW = math.max(1, math.floor((w - LAYOUT.BLOCK_GAP) / 2))
		end
		local innerW = math.max(1, cardW - 2 * LAYOUT.STAT_PAD_X)
		local labelW = math.max(1, math.floor(innerW * 0.6))
		local valueW = math.max(1, innerW - labelW)
		local heights = {}
		for c = 1, 2 do
			local card = statCards[c]
			local y = LAYOUT.STAT_PAD_Y
			local rowsOfCard = {}
			for i = 1, LAYOUT.STAT_ROW_COUNT do
				local row = statRows[i]
				if row.card == card then
					row.label:SetWidth(labelW)
					row.value:SetWidth(valueW)
					local h = math.max(LAYOUT.STAT_LINE, row.label:GetStringHeight() or 0, row.value:GetStringHeight() or 0) + 2 * LAYOUT.ROW_PAD
					row.top = y
					row.height = h
					rowsOfCard[#rowsOfCard + 1] = row
					row.label:ClearAllPoints()
					row.label:SetPoint("LEFT", card, "TOPLEFT", LAYOUT.STAT_PAD_X, -(y + h / 2))
					row.value:ClearAllPoints()
					row.value:SetPoint("RIGHT", card, "TOPRIGHT", -LAYOUT.STAT_PAD_X, -(y + h / 2))
					y = y + h + LAYOUT.CARD_ROW_GAP
				end
			end
			for k = 1, #rowsOfCard do
				local row = rowsOfCard[k]
				row.rule:ClearAllPoints()
				row.rule:SetPoint("TOPLEFT", card, "TOPLEFT", LAYOUT.STAT_PAD_X, -math.floor(row.top + row.height + 0.5))
				row.rule:SetPoint("TOPRIGHT", card, "TOPRIGHT", -LAYOUT.STAT_PAD_X, -math.floor(row.top + row.height + 0.5))
				row.rule:SetShown(k < #rowsOfCard)
			end
			heights[c] = math.max(1, math.floor(y - LAYOUT.CARD_ROW_GAP + LAYOUT.STAT_PAD_Y + 0.5))
			card:SetSize(cardW, heights[c])
		end
		local blockH = 0
		for c = 1, 2 do
			local card = statCards[c]
			card:ClearAllPoints()
			if browseLayout then
				card:SetPoint("TOPLEFT", statsFrame, "TOPLEFT", (c - 1) * (cardW + LAYOUT.BLOCK_GAP), 0)
				blockH = math.max(blockH, heights[c])
			else
				card:SetPoint("TOPLEFT", statsFrame, "TOPLEFT", 0, -((c == 1) and 0 or (heights[1] + LAYOUT.BLOCK_GAP)))
				blockH = (c == 1) and heights[1] or (heights[1] + LAYOUT.BLOCK_GAP + heights[2])
			end
		end
		statsFrame:SetSize(w, math.max(1, blockH))
		return math.max(1, blockH)
	end

	-- Lays out the three metric tiles across width w.
	local function LayoutMetrics(w)
		local cw = math.max(60, (w - 2 * LAYOUT.METRIC_GAP) / 3)
		local cards = { cardHistMkt, cardDemDay, cardDemHour }
		for i = 1, #cards do
			local c = cards[i]
			c:ClearAllPoints()
			c:SetSize(cw, LAYOUT.METRIC_H)
			c:SetPoint("TOPLEFT", metricsFrame, "TOPLEFT", (i - 1) * (cw + LAYOUT.METRIC_GAP), 0)
		end
	end

	-- The section title row at width w: the title on the left, the SYNC badge at the right end.
	local function LayoutTitleRow(w)
		local badgeW = math.ceil(badgeText:GetStringWidth() or 0) + 2 * LAYOUT.BADGE_PAD_X
		badge:ClearAllPoints()
		badge:SetPoint("TOPRIGHT", titleRow, "TOPRIGHT", 0, 0)
		badge:SetSize(badgeW, LAYOUT.BADGE_H)
		houseTitle:SetWidth(math.max(1, w - badgeW - LAYOUT.TITLE_GAP))
		houseTitle:ClearAllPoints()
		houseTitle:SetPoint("LEFT", titleRow, "LEFT", 0, 0)
		titleRow:SetSize(math.max(1, w), LAYOUT.BADGE_H)
	end

	-- The price column from (x, y) at width w, top to bottom: the house section (with Sync), the stats boxes when they stand in
	-- the column, the metric tiles and the NPC line. Each block hangs under the one before it (the first one sits at y), so a
	-- block that is not shown leaves no gap. Returns the y below the last line.
	local function StackColumn(x, y, w, withStats)
		local prev = nil
		local gap = 0
		local function Hang(frame, h)
			frame:ClearAllPoints()
			if prev then
				frame:SetPoint("TOPLEFT", prev, "BOTTOMLEFT", 0, -gap)
			else
				frame:SetPoint("TOPLEFT", content, "TOPLEFT", x, -y)
			end
			frame:SetWidth(math.max(1, w))
			if h then
				frame:SetHeight(math.max(1, h))
			end
			prev = frame
		end
		LayoutTitleRow(w)
		Hang(titleRow)
		gap = LAYOUT.TITLE_GAP
		Hang(houseRow)
		gap = LAYOUT.BLOCK_GAP
		y = y + LAYOUT.BADGE_H + LAYOUT.TITLE_GAP + LayoutHouseRow(w) + LAYOUT.BLOCK_GAP
		if withStats then
			Hang(statsFrame)
			y = y + LayoutStats(w) + LAYOUT.BLOCK_GAP
			gap = LAYOUT.BLOCK_GAP
		end
		Hang(metricsFrame, LAYOUT.METRIC_H)
		LayoutMetrics(w)
		y = y + LAYOUT.METRIC_H + LAYOUT.BLOCK_GAP
		gap = LAYOUT.BLOCK_GAP
		Hang(npcLine)
		return y + (npcLine:GetStringHeight() or 0)
	end

	-- Browse mode (Ver subasta): from y, the three columns of the prices block (the prototype's .ah-ppx): column one holds the
	-- house section, the metric tiles and the NPC line; the stats boxes take columns two and three. Returns the y below the block.
	local function StackBrowse(y, w)
		local col1W = math.floor((w - 2 * LAYOUT.BLOCK_GAP) * LAYOUT.BROWSE_COL1_SHARE + 0.5)
		local statsW = math.max(1, w - col1W - LAYOUT.BLOCK_GAP)
		local bottomCol1 = StackColumn(0, y, col1W, false)
		Place(statsFrame, col1W + LAYOUT.BLOCK_GAP, y, statsW)
		local statsBottom = y + LayoutStats(statsW)
		return math.max(bottomCol1, statsBottom)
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

	-- Lays the whole panel out from the top of the content, block by block, in the prototype's order, and sets the height of the
	-- scroll area. Each block is placed only when Refresh decided it shows.
	local function LayoutBlocks(w)
		-- The blocks that may not be shown lose their old anchors: only the ones placed below are anchored.
		statsFrame:ClearAllPoints()
		titleRow:ClearAllPoints()
		houseRow:ClearAllPoints()
		local y = LAYOUT.PANEL_PAD
		Place(header, 0, y, w, LAYOUT.ICON_SIZE)
		y = y + LAYOUT.ICON_SIZE + LAYOUT.BLOCK_GAP
		if shownRange then
			Place(rangeBar, 0, y, w, LAYOUT.RANGE_H)
			y = y + LAYOUT.RANGE_H + LAYOUT.BLOCK_GAP
		end
		if shownChart then
			-- The prototype's chart keeps its 600 x 200 shape under its axis texts, and is never shorter than CHART_PLOT_H.
			local chartH = math.max(LAYOUT.CHART_PLOT_H, math.floor(w / 3 + 0.5) + LAYOUT.CHART_AXIS_H)
			Place(chart, 0, y, w, chartH)
			y = y + chartH + LAYOUT.LEGEND_TOP_GAP
			Place(legend, 0, y, w)
			y = y + RefreshLegend() + LAYOUT.BLOCK_GAP
			if shownBestTimeRows > 0 then
				Place(bestTimeBox, 0, y, w)
				y = y + LayoutBestTime(w) + LAYOUT.BLOCK_GAP
			else
				bestTimeBox:Hide()
			end
		else
			bestTimeBox:Hide()
		end
		if shownStatsSlot then
			Place(statsFrame, 0, y, w)
			y = y + LayoutStats(w) + LAYOUT.BLOCK_GAP
		end
		if shownRequest then
			local reqH = LayoutRequestRow(w)
			Place(requestRow, 0, y, w, reqH)
			y = y + reqH + LAYOUT.BLOCK_GAP
		end
		if browseLayout then
			y = StackBrowse(y, w)
		else
			y = StackColumn(0, y, w, shownStatsColumn)
		end
		return y + LAYOUT.PANEL_PAD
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

	-- Sets the stats boxes' texts for the item and the house the stats block reads (StatsHouseFor).
	local function UpdateStats(key)
		local PE = Agio.PriceEngine
		local f = SideChart.FiguresOf(key, StatsHouseFor(key))
		local s = f.stats or {}
		-- The offers listed beside the panel are newer than the stored figures: the minimum and the count follow them.
		local lowest, listings = s.lowest, s.listings
		local offers = currentItem and currentItem.offers
		if type(offers) == "table" and #offers > 0 then
			lowest, listings = LowestUnitPrice(offers), #offers
		end
		local ownSales, ownSalesCount = nil, 0
		if PE and type(PE.GetOwnSalesPerDay) == "function" then
			ownSales, ownSalesCount = PE.GetOwnSalesPerDay(key)
		end
		local salesText = (type(s.salesPerDay) == "number" and s.salesPerDay > 0)
			and RateOrMissing(s.salesPerDay)
			or Text("stat_no_sales_data")
		local figures = {
			{ Text("stat_lowest"), MoneyOrMissing(lowest) },
			{ Text("stat_median14"), MoneyOrMissing(s.typical) },
			{ Text("stat_median60"), MoneyOrMissing(s.longTerm) },
			{ Text("stat_recent"), MoneyOrMissing(s.recent) },
			{ Text("stat_sales"), salesText },
			{ Text("stat_own_sales"), RateOrMissing(ownSales) },
			{ Text("stat_listings"), CountOrMissing(listings) },
			{ Text("stat_as_of"), DateOrMissing(s.asOfDay) },
			{ Text("stat_net", f.pct), MoneyOrMissing(f.net) },
			{ Text("stat_breakeven"), MoneyOrMissing(f.breakEven) },
		}
		if type(Agio.Log) == "function" then
			local _, demSource = nil, nil
			if PE and type(PE.GetDemand) == "function" then
				_, demSource = PE.GetDemand(key)
			end
			Agio.Log("debug", "ah.sidechart", "demand.resolved", "Side chart sales source resolved", {
				source = demSource or "none",
				hasOwnSales = ownSales ~= nil,
				ownSalesCount = ownSalesCount or 0,
			})
		end
		for i = 1, LAYOUT.STAT_ROW_COUNT do
			statRows[i].label:SetText(figures[i][1])
			statRows[i].value:SetText(figures[i][2])
		end
	end

	-- The request button and its status for the item. The row is hidden when Agio Sync is not active or when the history
	-- of every item is downloaded.
	local function RefreshRequest(key)
		local allItems = Agio.PriceEngine ~= nil and type(Agio.PriceEngine.IsHistoryAllItems) == "function"
			and Agio.PriceEngine.IsHistoryAllItems() == true
		if not syncOn or allItems then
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
		local hasHistory = Agio.PriceEngine ~= nil and key ~= nil and Agio.PriceEngine.HasPricebookHistory(key) == true
		Theme.SetButtonActive(requestBtn, requested)
		local waiting = requested and not hasHistory
		requestStatus:SetText(waiting and Text("chart_request_status") or "")
		requestStatus:SetShown(waiting)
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
			if Agio.PriceEngine.GetBestTime then
				UpdateBestTime(Agio.PriceEngine.GetBestTime(key))
			else
				UpdateBestTime(nil)
			end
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
			shownRange, shownChart, shownStats, shownStatsSlot, shownStatsColumn, shownRequest = false, false, false, false, false, false
			shownBestTimeRows = 0
			bestTimeBox:Hide()
			iconTex:SetTexture(nil)
			itemName:SetText("")
			npcLine:SetText("")
			cardHistMkt._val:SetText("—")
			cardDemDay._val:SetText("—")
			cardDemHour._val:SetText("—")
			chart:SetData({})
			header:Hide()
			rangeBar:Hide()
			legend:Hide()
			chart:Hide()
			houseRow:Hide()
			titleRow:Hide()
			statsFrame:Hide()
			scrollWrap:Hide()
			npcLine:Hide()
			requestRow:Hide()
			requestBtn:Hide()
			requestStatus:SetText("")
			requestStatus:Hide()
			metricsFrame:Hide()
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
		-- The neutral house has no chart: the stats block takes its place, and the range tabs go with the chart. Browse mode
		-- (Ver subasta) shows the chart and the stats together, in its three columns.
		local neutral = SideChart.IsNeutralMode()
		modeNeutral = neutral
		local chartShown = (not neutral) or browseLayout
		shownChart = chartShown
		shownRange = chartShown
		shownStatsSlot = neutral and not browseLayout
		shownStatsColumn = (not neutral) and (not browseLayout)
		shownStats = browseLayout or shownStatsSlot or shownStatsColumn
		rangeBar:SetShown(chartShown)
		legend:SetShown(chartShown)
		chart:SetShown(chartShown)
		statsFrame:SetShown(shownStats)
		houseRow:SetShown(true)
		titleRow:SetShown(true)
		npcLine:Show()
		metricsFrame:Show()
		local r, g, b = Theme.QualityColor(currentItem.quality)
		ApplyItemIcon(iconTex, currentItem)
		Theme.PaintItemIcon(iconBox, currentItem.quality)
		itemName:SetText(currentItem.name or "")
		itemName:SetTextColor(r, g, b, 1)

		local key = CurrentKey()
		RefreshRequest(key)
		local PE = Agio.PriceEngine
		local prices = PE and PE.GetPrice(key) or nil

		local perDay = PE and PE.GetDemand(key) or nil
		cardDemDay._val:SetText(PE and PE.FormatDemandDaily(perDay) or "—")
		cardDemHour._val:SetText(PE and PE.FormatDemandHourly(type(perDay) == "number" and perDay / 24 or nil) or "—")

		local liveMin = currentItem.offers and LowestUnitPrice(currentItem.offers) or nil

		-- The lowest live offer, else the stored buyout of today (its latest reading). The longTerm market card shows
		-- only the longTerm value: a market or minimum value is never substituted into it.
		-- The minimum is the latest lowest only (GetReference, tag "lowest"); a market value is never shown as the minimum.
		local refCopper, _, refTag = PE.GetReference(key, { house = Agio.AH.GetOpenHouseKey() })
		local minP = liveMin or (refTag == "lowest" and refCopper) or 0
		local histP = (prices and prices.longTerm) or 0

		if histP > 0 then
			cardHistMkt._val:SetText(Agio.Money.FormatCompact(histP))
		else
			cardHistMkt._val:SetText("—")
		end

		local vInfo = PE and PE.GetVendorInfo(key) or nil
		local vSell = (vInfo and vInfo.sell) or 0
		if vSell > 0 then
			local sellFmt = Agio.Money.FormatCompact(vSell)
			local coloured = minP > 0 and vSell > minP
			-- The NPC line is a render: its label follows the language (Agio.Theme.Text.SetComposed).
			Agio.Theme.Text.SetComposed(npcLine, function()
				local line = Text("chart_npc_sell", sellFmt)
				return coloured and ("|cff0CD29D" .. line .. "|r") or line
			end)
		else
			npcLine:SetText(Text("chart_npc_none"))
		end

		UpdateRangePicker()
		UpdateHouseRow(key)
		if shownStats then
			UpdateStats(key)
		end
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

	--- Browse mode (Ver subasta) on or off, set by the window before its controls are drawn: the stats and the house prices
	--- stand in three columns at the bottom (the chart is wider there, so it is taller). The panel is
	--- drawn again at once.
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
			if shownStats and payload.house == StatsHouseFor(key) then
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

	--- The stats boxes: their nine rows (label and value texts, top and height inside the box) and their two boxes.
	---@return table rows, table cards
	function panel:GetStatsBlock()
		return statRows, statCards
	end

	--- What the panel shows now: the neutral mode (the stats block in the chart's place), the stats boxes (in that place, under
	--- the house prices, or in browse mode's columns) and the chart with its legend and period. The house section is shown in
	--- every mode.
	---@return table
	function panel:GetModeState()
		return {
			neutral = modeNeutral,
			stats = shownStats,
			chart = shownChart,
			legend = shownChart,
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
		metrics = metricsFrame,
	}

	Refresh()
	return panel
end
