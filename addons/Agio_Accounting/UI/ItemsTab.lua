local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- The "Objetos" section of the accounting window (Agio_Accounting): one row per item with a sale, a purchase or an
-- expiration in the period and the character. The columns are the visible columns of the core grid "acc"
-- (Core/GridColumns.lua, edited in Configuración > Contabilidad > Columnas) and follow it live: the fixed item column,
-- then whichever movable columns are shown, in their saved order. The search matches the item names (Agio.ItemMatch).
-- The aside shows the selected item with its sale prices and the two actions: "Buscar en la Subasta" opens it in the
-- Auction House Buy tab, "Ver sus movimientos" opens the Movimientos section on its name.

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("accounting_window", {
		items_search_placeholder = { es = "Buscar (separa con ;)", en = "Search (separate with ;)" },
		items_empty = { es = "Sin objetos en este periodo", en = "No items in this period" },
		items_empty_search = { es = "Ningún objeto coincide con la búsqueda.", en = "No item matches the search." },
		-- The headers of the Objetos table, the prototype's (the column set is the grid "acc", Core/GridColumns.lua).
		col_sold = { es = "Vend.", en = "Sold" },
		col_bought = { es = "Comp.", en = "Bought" },
		col_spent = { es = "Gastado", en = "Spent" },
		col_received = { es = "Cobrado", en = "Received" },
		col_balance = { es = "Ganancia", en = "Gain" },
		col_avg_sale = { es = "Venta prom.", en = "Avg. sale" },
		col_avg_cost = { es = "Compra prom.", en = "Avg. buy" },
		col_stock = { es = "Pendiente", en = "Pending" },
		col_held = { es = "Tienes", en = "Held" },
		col_margin = { es = "Margen", en = "Margin" },
		col_expired = { es = "Expirados", en = "Expired" },
		col_lost = { es = "Perdido", en = "Lost" },
	})
end

local ALIGN = { LEFT = "LEFT", RIGHT = "RIGHT" }

local function T(key, ...)
	return Agio.Strings.T("accounting_window", key, ...)
end

local SEARCH_W = 220
local SEARCH_H = 30 -- the prototype's field height (.fd)
local SECTION_TOP = 1 -- the prototype's content starts 1 px under the header line of the window (the .hd block)
local NAME_MAX_W = 190 -- the prototype's first column of the dashboard tables (max-width 190 px, border-box, ellipsis)

local Items = {}
Agio.UI.ItemsTab = Items

local function Money(copper, signed)
	return Agio.AccountingWindow.Money(copper, signed)
end

local function PeriodText(key)
	return Agio.Strings.T("dashboard", "range_" .. string.lower(key or "7D"))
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

local function NumText(n)
	return tostring(tonumber(n) or 0)
end

local function MarginText(r)
	if r.margin == nil then
		return "—"
	end
	return tostring(math.floor(r.margin + 0.5)) .. "%"
end

local function MutedDash(value)
	return value == nil and "muted" or "neutral"
end

-- One definition per movable core catalog key: text, tone and the name colour of the cell.
local COLUMN_DEFS = {
	name = { text = function(r) return r.name end, rgb = NameRgb, maxWidth = NAME_MAX_W },
	bought = { text = function(r) return NumText(r.bought) end },
	spent = { text = function(r) return Money(r.spent) end },
	sold = { text = function(r) return NumText(r.sold) end },
	received = { text = function(r) return Money(r.received) end },
	balance = {
		text = function(r) return Money(r.gain, true) end,
		tone = function(r) if r.gain > 0 then return "good" elseif r.gain < 0 then return "warn" end return "neutral" end,
	},
	avg_sale = { text = function(r) return Money(r.avgSale) end, tone = function(r) return MutedDash(r.avgSale) end, sortValue = function(r) return r.avgSale end },
	avg_cost = { text = function(r) return Money(r.avgBuy) end, tone = function(r) return MutedDash(r.avgBuy) end, sortValue = function(r) return r.avgBuy end },
	stock = { text = function(r) return NumText(r.stock) end },
	held = { text = function(r) return NumText(r.held) end },
	margin = { text = MarginText, tone = function(r) return MutedDash(r.margin) end, sortValue = function(r) return r.margin end },
	expired = { text = function(r) return NumText(r.expired) end },
	lost = { text = function(r) return Money(r.lost) end },
}

-- The header tooltip of a grid column: its full name and what it means, the same texts the Configuración > Contabilidad >
-- Columnas list shows (the keys cfg_acc_<nameKey> and cfg_acc_<helpKey>, read on each hover).
local function GridColumnTip(nameKey, helpKey)
	return function()
		local name = nameKey and Agio.Strings.T("cfg", "cfg_acc_" .. nameKey) or nil
		local meaning = helpKey and Agio.Strings.T("cfg", "cfg_acc_" .. helpKey) or nil
		return Agio.Kit.ColumnTipText(name, meaning)
	end
end

-- The visible columns of the core grid "acc": the fixed item column first, then the saved visible order.
local function BuildColumns()
	local out = {}
	for _, c in ipairs(Agio.GridColumns.Visible("acc")) do
		local def = COLUMN_DEFS[c.key]
		if def then
			local labelKey = c.labelKey
			out[#out + 1] = {
				key = c.key,
				align = (c.align == "l") and ALIGN.LEFT or ALIGN.RIGHT,
				label = function() return T(labelKey) end,
				text = def.text,
				sortValue = def.sortValue,
				tone = def.tone,
				rgb = def.rgb,
				maxWidth = def.maxWidth,
				strong = true,
				tip = GridColumnTip(c.nameKey, c.helpKey),
			}
		end
	end
	return out
end

local function RowKey(r)
	return r.itemKey
end

--- Creates the section in `host`. `ctx` is the host's context: getPeriod(), getCharacter(), openSection(key, opts), aside.
---@param host Frame
---@param ctx table
---@return table view
function Items.Create(host, ctx)
	local Theme = Agio.Theme
	local view = { _figures = nil, _query = "", _selected = nil, _shown = {} }

	local bar = CreateFrame("Frame", nil, host)
	bar:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -SECTION_TOP)
	bar:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, -SECTION_TOP)
	bar:SetHeight(SEARCH_H)

	local box = Theme.Fields.CreateSearchBox(bar, { width = SEARCH_W, height = SEARCH_H, placeholder = T("items_search_placeholder"), tip = Agio.Strings.T("theme", "search_tip") })
	box:SetPoint("RIGHT", bar, "RIGHT", 0, 0)
	box:HookScript("OnTextChanged", function(self)
		view._query = self:GetText() or ""
		view._selected = nil
		view.Refresh()
	end)
	view._box = box

	local tableHost = CreateFrame("Frame", nil, host)
	-- The table sits under the search field by the variation's gap (the prototype's .ct gap).
	local function PlaceTable()
		tableHost:ClearAllPoints()
		tableHost:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -Theme.Num("gap"))
		tableHost:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)
	end
	PlaceTable()
	Theme.OnChange(PlaceTable)
	local tbl = Agio.UI.AccountingTable.Create(tableHost, {
		columns = BuildColumns(),
		grid = "acc",
		sortKey = "balance",
		sortDesc = true,
		onSelect = function(r)
			view._selected = r.itemKey
			view.ShowDetail()
		end,
	})
	view._table = tbl

	-- The column settings of Configuración > Contabilidad > Columnas apply live to the open table.
	if Agio.Events and type(Agio.Events.On) == "function" then
		Agio.Events.On("CONFIG_CHANGED", function(key)
			if key == nil or key == "accColumns" or key == "accColumnOrder" or key == "accColumnAlign" then
				tbl:SetColumns(BuildColumns())
			end
		end)
	end

	local detail = Agio.UI.AccountingItemDetail.Create(ctx.aside)
	-- The zones the guided tour lights (Agio.Tour): the search, the table and the aside.
	view.tourParts = {
		search = box, table = tbl.frame,
		asideBody = detail.body, asideEmpty = detail.empty, actions = { detail.findBtn, detail.movesBtn },
	}

	-- The rows the search keeps, in the table's order (the gain, highest first).
	local function Filtered()
		local out = {}
		local items = view._figures and view._figures.items or {}
		local matcher = Agio.ItemMatch
		local parts = matcher.ParseWide and matcher.ParseWide(view._query) or matcher.Parse(view._query)
		local useWide = matcher.MatchesWide ~= nil and parts.hasFuzzy ~= nil
		local function RunPass(allowFuzzy)
			for i = 1, #items do
				local ok
				if useWide then
					ok = matcher.MatchesWide(items[i].name, parts, allowFuzzy)
				else
					ok = matcher.Matches(items[i].name, parts)
				end
				if ok then
					out[#out + 1] = items[i]
				end
			end
		end
		RunPass(false)
		if #out == 0 and useWide and parts.hasFuzzy then
			RunPass(true)
		end
		return out
	end

	-- The aside shows the selected item. Without a selection it shows the first row of the table.
	function view.ShowDetail()
		local row = nil
		for i = 1, #view._shown do
			if view._shown[i].itemKey == view._selected then
				row = view._shown[i]
			end
		end
		if not row then
			row = view._shown[1]
			view._selected = row and row.itemKey or nil
		end
		if not row then
			Agio.UI.AccountingItemDetail.Empty(detail, T("empty_items"))
			return
		end
		tbl:SetSelected(view._selected)
		local name = row.name
		Agio.UI.AccountingItemDetail.Show(detail, {
			id = ItemIdOf(row.itemKey),
			name = name,
			period = PeriodText(ctx.getPeriod()),
			values = {
				tostring(row.sold),
				Money(row.avgSale),
				tostring(row.bought),
				Money(row.avgBuy),
				Money(row.gain, true),
				tostring(row.expired),
			},
			prices = Agio.AccountingWindow.SalePrices(view._figures.rows, row.itemKey),
			find = function() view.FindInAuction(row) end,
			moves = function() ctx.openSection("moves", { query = name }) end,
		})
	end

	--- Opens the item in the Auction House Buy tab, when that window is open (a toast says so otherwise).
	function view.FindInAuction(row)
		local id = ItemIdOf(row.itemKey)
		local AH = Agio.UI and Agio.UI.AHFrame
		if id and AH and type(AH.ShowBuyItem) == "function" and AH.ShowBuyItem(id) == true then
			return
		end
		Agio.Kit.Notify(T("detail_find_closed", row.name), "info")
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
		view._shown = Filtered()
		-- With a search on, an empty table says that no item matches it (the prototype's text).
		tbl.emptyText:SetText((view._query ~= "") and T("items_empty_search") or T("items_empty"))
		tbl:SetRows(view._shown, RowKey)
		view.ShowDetail()
	end

	--- The count of the window's subtitle: the movements of the period (the section shares it with Movimientos).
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

	--- The number of items of the period and the character, for the navigation's count (the prototype's "Objetos 24").
	---@return number
	function view.Count()
		return #CurrentFigures().items
	end

	return view
end
