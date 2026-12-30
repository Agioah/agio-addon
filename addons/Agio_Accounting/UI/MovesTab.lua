local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- The "Movimientos" section of the accounting window (Agio_Accounting): the movements of the period and the character,
-- newest first. One "Filtros" button filters by category (its menu lists each category with its count), the search matches
-- the item names (Agio.ItemMatch, ";" separates several searches), and the table selects a movement. The aside shows the
-- item of the selected movement. Built on the Dashboard host (RegisterTab): Refresh redraws it, Subtitle gives the count,
-- Open opens it on a search.

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("accounting_window", {
		filter_button = { es = "Filtros", en = "Filters" },
		filter_type = { es = "Tipo", en = "Type" },
		moves_all = { es = "Todo", en = "All" },
		moves_sale = { es = "Ventas", en = "Sales" },
		moves_buy = { es = "Compras", en = "Purchases" },
		moves_mail = { es = "Correo", en = "Mail" },
		moves_fee = { es = "Gastos", en = "Expenses" },
		moves_exp = { es = "Vencidas", en = "Expired" },
		moves_empty = { es = "Sin movimientos con este filtro", en = "No movements with this filter" },
		search_placeholder = { es = "Buscar (separa con ;)", en = "Search (separate with ;)" },
		col_time = { es = "Hora", en = "Time" },
		col_type = { es = "Tipo", en = "Type" },
		col_item = { es = "Objeto", en = "Item" },
		col_qty = { es = "Cant.", en = "Qty" },
		col_unit = { es = "Precio u.", en = "Unit price" },
		col_total = { es = "Total", en = "Total" },
		moves_col_time_name = { es = "Hora", en = "Time" },
		moves_col_time_help = { es = "Cuándo ocurrió el movimiento.", en = "When the movement happened." },
		moves_col_type_name = { es = "Tipo", en = "Type" },
		moves_col_type_help = { es = "Venta, compra, correo, gasto o subasta vencida.", en = "Sale, purchase, mail, expense or expired auction." },
		moves_col_item_name = { es = "Objeto", en = "Item" },
		moves_col_item_help = { es = "El objeto del movimiento.", en = "The item of the movement." },
		moves_col_qty_name = { es = "Cantidad", en = "Quantity" },
		moves_col_qty_help = { es = "Unidades del movimiento.", en = "Units in the movement." },
		moves_col_unit_name = { es = "Precio unitario", en = "Unit price" },
		moves_col_unit_help = { es = "Precio de cada unidad del movimiento.", en = "Price of each unit in the movement." },
		moves_col_total_name = { es = "Total", en = "Total" },
		moves_col_total_help = { es = "Importe total del movimiento.", en = "Total amount of the movement." },
		moves_col_char_name = { es = "Personaje", en = "Character" },
		moves_col_char_help = { es = "El personaje que hizo el movimiento.", en = "The character that made the movement." },
		type_sale = { es = "Venta", en = "Sale" },
		type_buy = { es = "Compra", en = "Purchase" },
		type_mail = { es = "Correo", en = "Mail" },
		type_fee = { es = "Gasto", en = "Expense" },
		type_exp = { es = "Vencida", en = "Expired" },
		type_other = { es = "Otro", en = "Other" },
		month_1 = { es = "ene", en = "Jan" },
		month_2 = { es = "feb", en = "Feb" },
		month_3 = { es = "mar", en = "Mar" },
		month_4 = { es = "abr", en = "Apr" },
		month_5 = { es = "may", en = "May" },
		month_6 = { es = "jun", en = "Jun" },
		month_7 = { es = "jul", en = "Jul" },
		month_8 = { es = "ago", en = "Aug" },
		col_character = { es = "Personaje", en = "Character" },
		month_9 = { es = "sep", en = "Sep" },
		month_10 = { es = "oct", en = "Oct" },
		month_11 = { es = "nov", en = "Nov" },
		month_12 = { es = "dic", en = "Dec" },
	})
end

local ALIGN = { LEFT = "LEFT", RIGHT = "RIGHT" }

local function T(key, ...)
	return Agio.Strings.T("accounting_window", key, ...)
end

local SECTION_TOP = 1 -- the prototype's content starts 1 px under the header line of the window (the .hd block)
local FILTER_GAP = 8 -- the prototype's .row gap, between the search box and the Filtros button
local SEARCH_H = 30 -- the prototype's field height (.fd), the height of the Filtros button too
local TYPE_TONE = { sale = "good", buy = "bad", mail = "good", fee = "bad", exp = "warn", other = "neutral" }
local TYPE_LABEL = { sale = "type_sale", buy = "type_buy", mail = "type_mail", fee = "type_fee", exp = "type_exp", other = "type_other" }
local CHIPS = { "all", "sale", "buy", "mail", "fee", "exp" }
local CHIP_LABEL = { all = "moves_all", sale = "moves_sale", buy = "moves_buy", mail = "moves_mail", fee = "moves_fee", exp = "moves_exp" }

local Moves = {}
Agio.UI.MovesTab = Moves

local function Now()
	return Agio.Client.Time()
end

local function PeriodText(key)
	return Agio.Strings.T("dashboard", "range_" .. string.lower(key or "7D"))
end

local function Money(copper, signed)
	return Agio.AccountingWindow.Money(copper, signed)
end

-- The day and month of an instant as the prototype writes them ("15 dic"), from the client's date function.
local function DayMonthText(ts)
	if type(ts) ~= "number" or ts <= 0 or type(_G.date) ~= "function" then
		return ""
	end
	local day = tonumber(_G.date("%d", ts)) or 0
	local month = tonumber(_G.date("%m", ts)) or 0
	if month < 1 or month > 12 then
		return ""
	end
	return tostring(day) .. " " .. T("month_" .. month)
end

-- The time of a movement, as the prototype's column: the clock for today, "15 dic 09:39" for an earlier day.
local function WhenText(ts, now)
	local time = Agio.LocalTime.TimeText(ts)
	if Agio.LocalTime.DayOf(ts) == Agio.LocalTime.DayOf(now) then
		return time
	end
	return DayMonthText(ts) .. " " .. time
end

local function RowKey(r)
	return table.concat({ tostring(r.ts), r.kind, tostring(r.itemKey), tostring(r.char), tostring(r.seq) }, "|")
end

local function ItemIdOf(itemKey)
	return itemKey and Agio.ItemKey and Agio.ItemKey.ToID(itemKey) or nil
end

-- The text colour of an item name: its quality colour (the prototype's .q0-.q5), nil while the client has not cached it.
local function NameRgb(r)
	local quality = r.itemKey and Agio.ItemInfo and Agio.ItemInfo.Quality(r.itemKey)
	if quality == nil then
		return nil
	end
	return Agio.Theme.QualityColor(quality)
end

-- The name of the character of a movement, without its realm.
local function CharacterName(key)
	return key and (tostring(key):match("^([^-]+)") or tostring(key)) or ""
end

local DASH = "—"
local function MutedDash(value)
	return value == nil and "muted" or "neutral"
end

-- The header tooltip of a Movimientos column: its full name and what it means (moves_col_<key>_name and _help).
local function MovesTip(key)
	return function()
		return Agio.Kit.ColumnTipText(T("moves_col_" .. key .. "_name"), T("moves_col_" .. key .. "_help"))
	end
end

local COLUMNS = {
	{ key = "ts", align = ALIGN.LEFT,
		tip = MovesTip("time"),
		label = function() return T("col_time") end, text = function(r) return WhenText(r.ts, Now()) end,
		tone = function() return "muted" end },
	{ key = "type", align = ALIGN.LEFT,
		tip = MovesTip("type"),
		label = function() return T("col_type") end, text = function(r) return T(TYPE_LABEL[r.cat] or "type_other") end,
		badge = function(r) return TYPE_TONE[r.cat] end, sortValue = function(r) return T(TYPE_LABEL[r.cat] or "type_other") end },
	{ key = "name", align = ALIGN.LEFT, minWidth = 120, -- the item gives way first, so the character column stays in view
		tip = MovesTip("item"),
		label = function() return T("col_item") end, text = function(r) return r.name end, rgb = NameRgb, strong = true },
	{ key = "qty", align = ALIGN.RIGHT,
		tip = MovesTip("qty"),
		label = function() return T("col_qty") end, text = function(r) return r.qty and tostring(r.qty) or DASH end,
		tone = function(r) return MutedDash(r.qty) end, strong = true },
	{ key = "unit", align = ALIGN.RIGHT,
		tip = MovesTip("unit"),
		label = function() return T("col_unit") end, text = function(r) return Money(r.unit) end,
		tone = function(r) return MutedDash(r.unit) end, sortValue = function(r) return r.unit end, strong = true },
	{ key = "total", align = ALIGN.RIGHT,
		tip = MovesTip("total"),
		label = function() return T("col_total") end, text = function(r) return Money(r.total, true) end,
		tone = function(r) if r.total and r.total > 0 then return "good" elseif r.total and r.total < 0 then return "bad" end return MutedDash(r.total) end,
		sortValue = function(r) return r.total end, strong = true },
	{ key = "char", align = ALIGN.LEFT,
		tip = MovesTip("char"),
		label = function() return T("col_character") end, text = function(r) return CharacterName(r.char) end,
		tone = function() return "muted" end },
}

--- Creates the section in `host`. `ctx` is the host's context: getPeriod(), getCharacter(), openSection(key, opts).
---@param host Frame
---@param ctx table  with `aside` (the frame of the aside, see Dashboard)
---@return table view
function Moves.Create(host, ctx)
	local Theme = Agio.Theme
	local view = { _figures = nil, _chip = "all", _query = "", _selected = nil, _shown = {} }

	local bar = CreateFrame("Frame", nil, host)
	bar:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -SECTION_TOP)
	bar:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, -SECTION_TOP)
	bar:SetHeight(SEARCH_H)

	local function ChipCount(key)
		return Agio.Money.GroupThousands(view._figures and view._figures.counts[key] or 0)
	end

	-- A category with its count, "Ventas (12)": the menu and the tooltip read it when they open.
	local function CategoryText(key)
		return T(CHIP_LABEL[key]) .. " (" .. ChipCount(key) .. ")"
	end

	local options = {}
	for i = 1, #CHIPS do
		local key = CHIPS[i]
		options[i] = { id = key, label = function() return CategoryText(key) end }
	end

	-- The one filter button (the prototype's Filtros): one group, Tipo. Its badge shows 1 while the category is not Todo.
	local filter = Theme.Choice.CreateFilterButton(bar, {
		text = function() return T("filter_button") end,
		height = SEARCH_H,
		groups = {
			{
				label = function() return T("filter_type") end,
				options = options,
				isOn = function(id) return view._chip == id end,
				choose = function(id)
					view._chip = id
					view._selected = nil
					view.Refresh()
				end,
				changed = function() return view._chip ~= "all" end,
				summary = function() return CategoryText(view._chip) end,
			},
		},
	})
	filter:SetPoint("TOPRIGHT", bar, "TOPRIGHT", 0, 0)

	-- The search box takes the free width left of the button (the prototype's .row: the search grows, the button keeps its size).
	local box = Theme.Fields.CreateSearchBox(bar, { height = SEARCH_H, placeholder = T("search_placeholder"), tip = Agio.Strings.T("theme", "search_tip") })
	box:SetPoint("TOPLEFT", bar, "TOPLEFT", 0, 0)
	box:SetPoint("BOTTOMRIGHT", filter, "BOTTOMLEFT", -FILTER_GAP, 0)
	box:HookScript("OnTextChanged", function(self)
		view._query = self:GetText() or ""
		view._selected = nil
		view.Refresh()
	end)
	view._box = box
	view._filter = filter

	local tableHost = CreateFrame("Frame", nil, host)
	-- The table sits under the search row by the variation's gap (the prototype's .ct gap).
	local function PlaceTable()
		tableHost:ClearAllPoints()
		tableHost:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -Theme.Num("gap"))
		tableHost:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
	end
	PlaceTable()
	Theme.OnChange(PlaceTable)
	local tbl = Agio.UI.AccountingTable.Create(tableHost, {
		columns = COLUMNS,
		empty = T("moves_empty"),
		onSelect = function(r)
			view._selected = r
			view.ShowDetail()
		end,
	})
	view._table = tbl

	-- The aside: the item of the selected movement.
	local detail = Agio.UI.AccountingItemDetail.Create(ctx.aside)
	view._detail = detail
	-- The zones the guided tour lights (Agio.Tour): the filter, the search, the table and the aside.
	view.tourParts = {
		filter = filter, search = box, filters = { filter, box }, table = tbl.frame,
		asideBody = detail.body, asideEmpty = detail.empty, actions = { detail.findBtn, detail.movesBtn },
	}

	-- The rows the category and the search keep, in the order of the period (newest first).
	local function Filtered()
		local out = {}
		local rows = view._figures and view._figures.rows or {}
		local matcher = Agio.ItemMatch
		local parts = matcher.ParseWide and matcher.ParseWide(view._query) or matcher.Parse(view._query)
		local useWide = matcher.MatchesWide ~= nil and parts.hasFuzzy ~= nil
		local function RunPass(allowFuzzy)
			for i = 1, #rows do
				local r = rows[i]
				local catOk = view._chip == "all" or r.cat == view._chip
				local nameOk
				if useWide then
					nameOk = matcher.MatchesWide(r.name, parts, allowFuzzy)
				else
					nameOk = matcher.Matches(r.name, parts)
				end
				if catOk and nameOk then
					out[#out + 1] = r
				end
			end
		end
		RunPass(false)
		if #out == 0 and useWide and parts.hasFuzzy then
			RunPass(true)
		end
		return out
	end

	-- The aside shows the selected movement's item. Without a selection it shows the first movement with an item.
	function view.ShowDetail()
		local r = view._selected
		if not r then
			for i = 1, #view._shown do
				if view._shown[i].itemKey then
					r = view._shown[i]
					break
				end
			end
			view._selected = r
		end
		if not r then
			Agio.UI.AccountingItemDetail.Empty(detail, T("empty_moves"))
			return
		end
		if not r.itemKey then
			Agio.UI.AccountingItemDetail.Empty(detail, T("empty_moves_no_item"))
			return
		end
		tbl:SetSelected(RowKey(r))
		local id = ItemIdOf(r.itemKey)
		local prices = Agio.AccountingWindow.SalePrices(view._figures.rows, r.itemKey)
		local item = nil
		for i = 1, #view._figures.items do
			if view._figures.items[i].itemKey == r.itemKey then
				item = view._figures.items[i]
			end
		end
		item = item or { sold = 0, bought = 0, expired = 0, received = 0, spent = 0, gain = 0 }
		Agio.UI.AccountingItemDetail.Show(detail, {
			id = id,
			name = r.name,
			period = PeriodText(ctx.getPeriod()),
			values = {
				tostring(item.sold),
				Money(item.avgSale),
				tostring(item.bought),
				Money(item.avgBuy),
				Money(item.gain, true),
				tostring(item.expired),
			},
			prices = prices,
			find = function() view.FindInAuction(r) end,
			moves = function()
				view.Open({ query = r.name })
				view.Refresh()
			end,
		})
	end

	--- Opens the item of a movement in the Auction House Buy tab, when that window is open (a toast says so otherwise).
	function view.FindInAuction(r)
		local id = ItemIdOf(r.itemKey)
		local AH = Agio.UI and Agio.UI.AHFrame
		if id and AH and type(AH.ShowBuyItem) == "function" and AH.ShowBuyItem(id) == true then
			return
		end
		Agio.Kit.Notify(T("detail_find_closed", r.name), "info")
	end

	-- Reads the figures of the window's period and character. The navigation reads the count of every section at each
	-- layout, not only the one on screen, so the figures are read again when the period or the character changed since
	-- they were read, or when the ledger changed (ACCOUNTING_UPDATED).
	local function BuildFigures()
		local period, char = ctx.getPeriod(), ctx.getCharacter()
		view._figures = Agio.AccountingWindow.Build(Agio.Accounting.Store(), { period = period, char = char })
		view._figuresPeriod, view._figuresChar, view._stale = period, char, false
		return view._figures
	end

	local function CurrentFigures()
		if view._figures == nil or view._stale or view._figuresPeriod ~= ctx.getPeriod() or view._figuresChar ~= ctx.getCharacter() then
			return BuildFigures()
		end
		return view._figures
	end

	if Agio.Events and type(Agio.Events.On) == "function" then
		Agio.Events.On(Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ACCOUNTING_UPDATED or "ACCOUNTING_UPDATED", function()
			view._stale = true
		end)
	end

	--- Redraws the section for the window's period and character.
	function view.Refresh()
		BuildFigures()
		filter:Refresh()
		view._shown = Filtered()
		tbl:SetRows(view._shown, RowKey)
		view.ShowDetail()
	end

	--- The count of the window's subtitle: the movements of the period.
	---@return string|nil
	function view.Subtitle()
		if not view._figures then
			return nil
		end
		local n = #view._figures.rows
		if n == 1 then
			return T("moves_one", n)
		end
		return T("moves_many", n)
	end

	--- The number of movements of the period and the character, for the navigation's count (the prototype's "Movimientos 140").
	---@return number
	function view.Count()
		return #CurrentFigures().rows
	end

	--- Opens the section on a search (the "Ver sus movimientos" action of the item detail).
	---@param opts table|nil { query = string }
	function view.Open(opts)
		view._chip = "all"
		view._query = (opts and opts.query) or ""
		view._box:SetText(view._query)
		view._selected = nil
	end

	return view
end
