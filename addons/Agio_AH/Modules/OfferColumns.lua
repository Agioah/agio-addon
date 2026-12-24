local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local OfferColumns = {}
Agio.MODULES.OfferColumns = OfferColumns

-- Padding of the grid: left of the first column, between two columns and right of the trailing buy column. A cell keeps
-- 10 px on each side of its content (the prototype's td).
local OFFER_CELL_PAD = 10
local OFFER_LEFT_PAD = OFFER_CELL_PAD
local OFFER_GAP = 2 * OFFER_CELL_PAD
local MIN_COLUMN_W = 28

-- The offer columns. Each has three i18n keys in the "cfg" namespace (Config/ConfigStrings.lua): `labelKey` is the SHORT
-- header of the grid (about 9 letters), `nameKey` the full name and `helpKey` what the column means (the configuration list
-- and the header tooltip). `weight` sizes the column in the grid and in the configuration preview.
local CATALOG = {
	{ key = "mktPct",     labelKey = "cfg_col_mkt_pct",    nameKey = "cfg_col_mkt_pct_name",    helpKey = "cfg_col_mkt_pct_help",    default = true,  weight = 1.10 },
	{ key = "owners",     labelKey = "cfg_col_owners",     nameKey = "cfg_col_owners_name",     helpKey = "cfg_col_owners_help",     default = true,  weight = 0.85 },
	{ key = "qty",        labelKey = "cfg_col_qty",        nameKey = "cfg_col_qty_name",        helpKey = "cfg_col_qty_help",        default = true,  weight = 0.75 },
	{ key = "price",      labelKey = "cfg_col_price_unit", nameKey = "cfg_col_price_unit_name", helpKey = "cfg_col_price_unit_help", default = true,  weight = 1.35 },
	{ key = "flip",       labelKey = "cfg_col_flip",       nameKey = "cfg_col_flip_name",       helpKey = "cfg_col_flip_help",       default = true,  weight = 1.00 },
	{ key = "total",      labelKey = "cfg_col_total",      nameKey = "cfg_col_total_name",      helpKey = "cfg_col_total_help",      default = false, weight = 1.20 },
	{ key = "cumQty",     labelKey = "cfg_col_cum",        nameKey = "cfg_col_cum_name",        helpKey = "cfg_col_cum_help",        default = false, weight = 0.80 },
	{ key = "vendorDiff", labelKey = "cfg_col_npc",        nameKey = "cfg_col_npc_name",        helpKey = "cfg_col_npc_help",        default = false, weight = 1.10 },
	{ key = "roiPct",     labelKey = "cfg_col_roi",        nameKey = "cfg_col_roi_name",        helpKey = "cfg_col_roi_help",        default = false, weight = 0.85 },
	{ key = "histPct",    labelKey = "cfg_col_hist_pct",   nameKey = "cfg_col_hist_pct_name",   helpKey = "cfg_col_hist_pct_help",   default = false, weight = 0.95 },
}

local BY_KEY = {}
for i = 1, #CATALOG do
	BY_KEY[CATALOG[i].key] = CATALOG[i]
end

--- The SHORT header of a column, in the client's language (the grid header and the configuration preview).
---@param key string
---@return string
function OfferColumns.HeaderLabel(key)
	local col = BY_KEY[key]
	if not col then
		return ""
	end
	return Agio.Strings.T("cfg", col.labelKey)
end

--- The hover of a grid header cell: a frame that carries the column key it shows the tooltip of.
---@class AHColumnHit: Frame
---@field _key string|nil the column key of the header cell

--- The hover of a grid header cell: a transparent frame over the header text `fs` of column `key`, kept by the caller in
--- `hits` at position `index`. Its tooltip is the column's full name and meaning (OfferColumns.TipText). Returns the frame.
---@param hits AHColumnHit[]
---@param index integer
---@param parent Frame
---@param fs FontString
---@param key string
---@return AHColumnHit
function OfferColumns.PlaceHeaderHit(hits, index, parent, fs, key)
	local hit = hits[index]
	if not hit then
		local created = CreateFrame("Frame", nil, parent)
		---@cast created AHColumnHit
		hit = created
		Agio.Kit.InstallColumnTip(hit, function() return OfferColumns.TipText(hit._key) end)
		hits[index] = hit
	end
	hit._key = key
	hit:ClearAllPoints()
	hit:SetAllPoints(fs)
	hit:Show()
	return hit
end

--- The tooltip of a column header: "<full name>: <meaning>" in the client's language (nil for an unknown key).
---@param key string
---@return string|nil
function OfferColumns.TipText(key)
	local col = BY_KEY[key]
	if not col then
		return nil
	end
	return Agio.Kit.ColumnTipText(Agio.Strings.T("cfg", col.nameKey), Agio.Strings.T("cfg", col.helpKey))
end

local function EmitColumnsChanged(...)
	if not (Agio.Events and Agio.Events.Emit) then
		return
	end
	local ev = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.OFFER_COLUMNS_CHANGED)
		or "OFFER_COLUMNS_CHANGED"
	Agio.Events.Emit(ev, ...)
end

local function EnsureDb()
	return Agio.Config.Store()
end

local function SanitizeOrder(raw)
	local clean = {}
	local seen = {}
	if type(raw) == "table" then
		for i = 1, #raw do
			local k = raw[i]
			if type(k) == "string" and BY_KEY[k] and not seen[k] then
				seen[k] = true
				clean[#clean + 1] = k
			end
		end
	end
	for i = 1, #CATALOG do
		local k = CATALOG[i].key
		if not seen[k] then
			seen[k] = true
			clean[#clean + 1] = k
		end
	end
	return clean
end

local function EnsureOffersLayout()
	local db = EnsureDb()
	if type(db.windowLayout) ~= "table" then
		db.windowLayout = {}
	end
	if type(db.windowLayout.ah_offers) ~= "table" then
		db.windowLayout.ah_offers = {}
	end
	local layout = db.windowLayout.ah_offers
	if type(layout.columns) ~= "table" and type(rawget(db, "offerColumns")) == "table" then
		layout.columns = rawget(db, "offerColumns")
		rawset(db, "offerColumns", nil)
	end
	if type(layout.order) ~= "table" and type(rawget(db, "offerColumnOrder")) == "table" then
		layout.order = rawget(db, "offerColumnOrder")
		rawset(db, "offerColumnOrder", nil)
	end
	if type(layout.align) ~= "table" and type(rawget(db, "offerColumnAlign")) == "table" then
		layout.align = rawget(db, "offerColumnAlign")
		rawset(db, "offerColumnAlign", nil)
	end
	return layout
end

-- The alignment of each column ("l" | "c" | "r"), saved per column in windowLayout.ah_offers.align; a missing entry is "r" (every column
-- of the offer grid is numeric by default, and the configuration may change it).
local DEFAULT_ALIGN = "r"
local ALIGNS = { l = true, c = true, r = true }

local function EnsureAlign()
	local layout = EnsureOffersLayout()
	if type(layout.align) ~= "table" then
		layout.align = {}
	end
	return layout.align
end

local function EnsurePrefs()
	local layout = EnsureOffersLayout()
	if type(layout.columns) ~= "table" then
		local init = {}
		for i = 1, #CATALOG do
			init[CATALOG[i].key] = CATALOG[i].default
		end
		layout.columns = init
	end
	return layout.columns
end

local function EnsureOrder()
	local layout = EnsureOffersLayout()
	local clean = SanitizeOrder(layout.order)
	layout.order = clean
	return clean
end

---@return table[]
function OfferColumns.GetCatalog()
	return CATALOG
end

---@return string[]
function OfferColumns.GetOrder()
	local order = EnsureOrder()
	local copy = {}
	for i = 1, #order do
		copy[i] = order[i]
	end
	return copy
end

--- The alignment of a column: "l", "c" or "r" (its saved one, "r" by default). An unknown key reads "r".
---@param key string
---@return string
function OfferColumns.AlignOf(key)
	if not BY_KEY[key] then
		return DEFAULT_ALIGN
	end
	local saved = EnsureAlign()[key]
	if type(saved) == "string" and ALIGNS[saved] then
		return saved
	end
	return DEFAULT_ALIGN
end

--- Saves the alignment of a column ("l", "c" or "r"). Refused (false) for an unknown column or alignment.
---@param key string
---@param align string
---@return boolean
function OfferColumns.SetAlign(key, align)
	if not BY_KEY[key] or not ALIGNS[align] then
		return false
	end
	if OfferColumns.AlignOf(key) == align then
		return true
	end
	EnsureAlign()[key] = align
	Agio.Log("debug", "ah.cols", "column.align", "Offer column alignment updated", { key = key, align = align })
	EmitColumnsChanged("align", key, align)
	return true
end

---@param orderList string[]
---@return boolean
function OfferColumns.SetOrder(orderList)
	if type(orderList) ~= "table" then
		return false
	end
	local current = EnsureOrder()
	local clean = SanitizeOrder(orderList)
	local changed = (#clean ~= #current)
	if not changed then
		for i = 1, #clean do
			if clean[i] ~= current[i] then
				changed = true
				break
			end
		end
	end
	if not changed then
		return false
	end
	EnsureOffersLayout().order = clean
	Agio.Log("debug", "ah.cols", "column.order", "Offer column order updated", { count = #clean })
	EmitColumnsChanged("order", clean)
	return true
end

---@param fromIdx number
---@param toIdx number
---@return boolean
function OfferColumns.MoveColumn(fromIdx, toIdx)
	local order = OfferColumns.GetOrder()
	local n = #order
	local src = math.floor(tonumber(fromIdx) or 0)
	local dst = math.floor(tonumber(toIdx) or 0)
	if src < 1 or src > n or dst < 1 or dst > n or src == dst then
		return false
	end
	local key = table.remove(order, src)
	table.insert(order, dst, key)
	return OfferColumns.SetOrder(order)
end

---@param key string
---@return boolean
function OfferColumns.IsEnabled(key)
	local def = BY_KEY[key]
	if not def then
		return false
	end
	local prefs = EnsurePrefs()
	if prefs[key] == nil then
		return def.default
	end
	return prefs[key] == true
end

local function CountEnabled()
	local n = 0
	for i = 1, #CATALOG do
		if OfferColumns.IsEnabled(CATALOG[i].key) then
			n = n + 1
		end
	end
	return n
end

---@param key string
---@param enabled boolean
---@return boolean
function OfferColumns.SetEnabled(key, enabled)
	if not BY_KEY[key] then
		return false
	end
	local want = enabled == true
	local cur = OfferColumns.IsEnabled(key)
	if cur == want then
		return true
	end
	if not want and CountEnabled() <= 1 then
		return false
	end
	local prefs = EnsurePrefs()
	prefs[key] = want
	Agio.Log("debug", "ah.cols", "column.set", "Offer column toggled", { key = key, enabled = want })
	EmitColumnsChanged(key, want)
	return true
end

---@param key string
---@return boolean
function OfferColumns.Toggle(key)
	return OfferColumns.SetEnabled(key, not OfferColumns.IsEnabled(key))
end

---@return table[]
function OfferColumns.GetVisible()
	local order = EnsureOrder()
	local out = {}
	for i = 1, #order do
		local key = order[i]
		if OfferColumns.IsEnabled(key) then
			out[#out + 1] = BY_KEY[key]
		end
	end
	if #out == 0 then
		out[1] = BY_KEY.price or CATALOG[4] -- price fallback
	end
	return out
end

--- A price as an exact percentage of a reference (no rounding): the value the `% MKT` and `% HIST.` columns sort by, and
--- the figure FormatPctColor rounds for display. nil when either value is unknown.
---@param price number|nil  copper
---@param refPrice number|nil  copper
---@return number|nil
function OfferColumns.PctOf(price, refPrice)
	if type(price) ~= "number" or price <= 0 or type(refPrice) ~= "number" or refPrice <= 0 then
		return nil
	end
	return (price / refPrice) * 100
end

--- A price as a percentage of a reference, with its colour (green below 95, white 95 to 105, gold to 120, red above):
--- the figure of the `% MKT` and `% HIST.` columns and of the Top sellers rows. nil when either value is unknown, so
--- the caller decides what an empty cell shows.
---@param price number|nil  copper
---@param refPrice number|nil  copper
---@return string|nil
function OfferColumns.FormatPctColor(price, refPrice)
	local exact = OfferColumns.PctOf(price, refPrice)
	if not exact then
		return nil
	end
	local pct = math.floor(exact + 0.5)
	local token
	if pct < 95 then
		token = "good"
	elseif pct <= 105 then
		token = "text"
	elseif pct <= 120 then
		token = "warn"
	else
		token = "bad"
	end
	return Agio.Theme.ColorCode(token) .. tostring(pct) .. "%|r"
end

-- What a formatter returns for a cell with no value: nil, so FormatCell substitutes the placeholder it was given.
local EMPTY_CELL = "—"

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		offer_sellers_short = { es = "%d v.", en = "%d s." },
		offer_flip_target = { es = "Objetivo", en = "Target" },
	})
end

local function T(key, ...)
	if Agio.Strings and Agio.Strings.T then
		return Agio.Strings.T("ah", key, ...)
	end
	return key
end

local FORMATTERS = {
	mktPct = function(ctx)
		local offer = ctx.offer
		return OfferColumns.FormatPctColor(offer and (offer.unitPrice or offer.price), ctx.marketPrice)
	end,

	owners = function(ctx)
		local offer = ctx.offer
		if not offer then return nil end
		local owners = tonumber(offer.ownerCount) or 0
		if owners > 0 and offer.isMine then
			return T("offer_sellers_short", owners) .. " |cff0CD29D" .. T("buy_offer_mine") .. "|r"
		end
		if owners > 0 then
			return T("offer_sellers_short", owners)
		end
		if offer.isMine then
			return "|cff0CD29D" .. T("buy_offer_mine") .. "|r"
		end
		return nil
	end,

	qty = function(ctx)
		local offer = ctx.offer
		return tostring((offer and offer.qty) or 1)
	end,

	price = function(ctx)
		local offer = ctx.offer
		local unit = offer and (offer.unitPrice or offer.price) or 0
		return Agio.Money.FormatCompact(unit)
	end,

	flip = function(ctx)
		local mark = ctx.flipMark
		if mark and mark.role == "profit" then
			return "|cff0CD29D+" .. Agio.Money.FormatCompact(mark.unitProfit or 0) .. "|r"
		end
		if mark and mark.role == "target" then
			return "|cffDCA77F" .. T("offer_flip_target") .. "|r"
		end
		return nil
	end,

	total = function(ctx)
		local offer = ctx.offer
		if not offer then
			return nil
		end
		-- Non-commodity offers carry the whole-stack buyout in `price`; commodities carry the unit.
		local total = tonumber(offer.price) or 0
		if offer.isCommodity ~= false then
			total = total * (tonumber(offer.qty) or 1)
		end
		return Agio.Money.FormatCompact(total)
	end,

	cumQty = function(ctx)
		local offer = ctx.offer
		return tostring(ctx.cumQty or (offer and offer.qty) or 1)
	end,

	vendorDiff = function(ctx)
		local offer = ctx.offer
		local price = tonumber(offer and offer.price) or 0
		local vSell = tonumber(ctx.vendorSell) or 0
		if vSell <= 0 or price <= 0 then
			return nil
		end
		local diff = vSell - price
		if diff > 0 then
			return "|cff0CD29D+" .. Agio.Money.FormatCompact(diff) .. "|r"
		end
		return "|cff888888-" .. Agio.Money.FormatCompact(-diff) .. "|r"
	end,

	roiPct = function(ctx)
		local offer = ctx.offer
		local price = tonumber(offer and (offer.unitPrice or offer.price)) or 0
		if price <= 0 then
			return nil
		end
		local ref = nil
		if ctx.flipMark and ctx.flipMark.role == "profit" and tonumber(ctx.targetPrice) and tonumber(ctx.targetPrice) > 0 then
			ref = tonumber(ctx.targetPrice)
		elseif tonumber(ctx.marketPrice) and tonumber(ctx.marketPrice) > 0 then
			ref = tonumber(ctx.marketPrice)
		end
		if not ref or ref <= 0 then
			return nil
		end
		local netRef = Agio.Money.NetAfterCut(ref)
		local roi = math.floor((((netRef - price) / price) * 100) + 0.5)
		if roi > 0 then
			return "|cff0CD29D+" .. tostring(roi) .. "%|r"
		end
		if roi < 0 then
			return "|cffFF4D4D" .. tostring(roi) .. "%|r"
		end
		return "0%"
	end,

	histPct = function(ctx)
		local offer = ctx.offer
		return OfferColumns.FormatPctColor(offer and (offer.unitPrice or offer.price), ctx.histPrice)
	end,
}

-- Pure deterministic formatter for any of the 10 offer columns. A cell with no value shows emptyText: "—" by default,
-- "" where the caller wants the cell left empty (the Buy listings).
---@param key string
---@param ctx table
---@param emptyText string|nil
---@return string
function OfferColumns.FormatCell(key, ctx, emptyText)
	local empty = emptyText or EMPTY_CELL
	local fn = FORMATTERS[key]
	if not fn or type(ctx) ~= "table" then
		return empty
	end
	return fn(ctx) or empty
end

-- Computes proportional column rects { key, label, align, x, width } inside [leftPad .. totalW - rightReserve].
---@param totalW number
---@param rightReserve number
---@return table[]
function OfferColumns.ComputeLayout(totalW, rightReserve)
	local cols = OfferColumns.GetVisible()
	local leftPad = OFFER_LEFT_PAD
	local gap = OFFER_GAP
	local avail = math.max(120, (tonumber(totalW) or 460) - leftPad - (tonumber(rightReserve) or 74) - (gap * math.max(0, #cols - 1)))
	local sumW = 0
	for i = 1, #cols do
		sumW = sumW + cols[i].weight
	end
	if sumW <= 0 then sumW = 1 end

	local out = {}
	local cursorX = leftPad
	for i = 1, #cols do
		local c = cols[i]
		local cw = math.max(28, math.floor((c.weight / sumW) * avail))
		out[i] = {
			key = c.key,
			label = OfferColumns.HeaderLabel(c.key),
			align = Agio.GridColumns.Justify(OfferColumns.AlignOf(c.key)),
			x = cursorX,
			width = cw,
		}
		cursorX = cursorX + cw + gap
	end
	return out
end

-- Grid layout with horizontal scroll. The trailing action column (the row button, actionW wide) is the last scrolling
-- column: it is clipped and revealed like the others. While every column keeps its natural width (minWidth(index, key, label)
-- measures its header and its texts), the columns and the action column share the row in proportion to it, as the
-- prototype's HTML table does (Theme.Table.ShareWidth). When they would not fit, the first column stays pinned at its natural
-- width and the others take their natural widths one after another, from viewLeft on: the caller clips them to that view,
-- moves them by GridHScroll.CellX and places the action cell at actionX.
---@param totalW number
---@param minWidth fun(index: integer, key: string, label: string): number
---@param actionW number width of the trailing action column
---@return table result { layout = table[], viewLeft = number, actionX = number, rightPad = number, plan = table, scrollW = number }
function OfferColumns.ComputeGridLayout(totalW, minWidth, actionW)
	local GridHScroll = Agio.UI.GridHScroll
	local cols = OfferColumns.GetVisible()
	local width = tonumber(totalW) or 460
	local buyW = tonumber(actionW) or 0
	local cellW, labels = {}, {} -- the width of each cell: its content and the padding on both sides
	local scrollWidths, scrollW = {}, 0
	for i = 1, #cols do
		labels[i] = OfferColumns.HeaderLabel(cols[i].key)
		cellW[i] = math.max(MIN_COLUMN_W, tonumber(minWidth(i, cols[i].key, labels[i])) or 0) + 2 * OFFER_CELL_PAD
	end
	cellW[#cols + 1] = buyW + 2 * OFFER_CELL_PAD
	for i = 2, #cellW do
		scrollWidths[#scrollWidths + 1] = cellW[i]
		scrollW = scrollW + cellW[i]
	end
	local plan = GridHScroll.Plan(cellW[1], scrollWidths, width)
	if plan.fits then
		cellW = Agio.Theme.Table.ShareWidth(cellW, width)
	end

	local layout, cursorX = {}, 0
	for i = 1, #cols do
		layout[i] = {
			key = cols[i].key,
			label = labels[i],
			align = Agio.GridColumns.Justify(OfferColumns.AlignOf(cols[i].key)),
			x = cursorX + OFFER_CELL_PAD,
			width = cellW[i] - 2 * OFFER_CELL_PAD,
		}
		cursorX = cursorX + cellW[i]
	end
	local actionX = cursorX + OFFER_CELL_PAD
	local viewLeft = cellW[1]
	return {
		layout = layout,
		viewLeft = viewLeft,
		actionX = actionX,
		-- The right-aligned action of the Sell table: the right end of its cell.
		actionRightX = cursorX + cellW[#cols + 1] - OFFER_CELL_PAD - buyW,
		rightPad = 0,
		plan = plan,
		scrollW = scrollW,
	}
end

---@return number
function OfferColumns.GetBuySplitRatio()
	local db = EnsureDb()
	local layout = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah_buy")
	local saved = type(layout) == "table" and tonumber(layout.splitRatio) or nil
	if not saved and tonumber(rawget(db, "buyNavSplitRatio")) then
		saved = tonumber(rawget(db, "buyNavSplitRatio"))
		if Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah_buy", { splitRatio = saved })
		end
		rawset(db, "buyNavSplitRatio", nil)
	end
	if saved and saved >= 0.20 and saved <= 0.75 then
		return saved
	end
	return 0.40
end

---@param ratio number
function OfferColumns.SetBuySplitRatio(ratio)
	local db = EnsureDb()
	local clamped = math.max(0.20, math.min(0.75, tonumber(ratio) or 0.40))
	if Agio.Config and Agio.Config.SaveLayout then
		Agio.Config.SaveLayout("ah_buy", { splitRatio = clamped })
	end
	rawset(db, "buyNavSplitRatio", nil)
end

function OfferColumns.ResetDefaults()
	local layout = EnsureOffersLayout()
	local init = {}
	local order = {}
	for i = 1, #CATALOG do
		init[CATALOG[i].key] = CATALOG[i].default
		order[i] = CATALOG[i].key
	end
	layout.columns = init
	layout.order = order
	layout.align = {}
	OfferColumns.SetBuySplitRatio(0.40)
	Agio.Log("info", "ah.columns", "columns.reset", "Offer columns, order and split reset to defaults")
	EmitColumnsChanged("reset", true)
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit("AH_LAYOUT_RESET")
	end
end

function OfferColumns.ResetForTests()
	if Agio.db and type(Agio.db.windowLayout) == "table" then
		Agio.db.windowLayout.ah_offers = nil
	end
	if Agio.db then
		rawset(Agio.db, "offerColumns", nil)
		rawset(Agio.db, "offerColumnOrder", nil)
		rawset(Agio.db, "offerColumnAlign", nil)
	end
end
