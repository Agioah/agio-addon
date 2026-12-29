local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("dashboard_farm", {
		kpi_sessions = { es = "Sesiones", en = "Sessions" },
		kpi_sessions_hint = { es = "en este periodo", en = "in this period" },
		kpi_time = { es = "Tiempo farmeando", en = "Farming time" },
		kpi_time_hint = { es = "horas acumuladas", en = "accumulated hours" },
		kpi_total = { es = "Total", en = "Total" },
		kpi_total_hint = { es = "oro más objetos", en = "gold plus items" },
		kpi_rate = { es = "Oro por hora", en = "Gold per hour" },
		kpi_rate_hint = { es = "promedio del periodo", en = "average for the period" },
		col_date = { es = "Fecha", en = "Date" },
		col_character = { es = "Personaje", en = "Character" },
		col_duration = { es = "Duración", en = "Duration" },
		col_money = { es = "Oro", en = "Gold" },
		col_items = { es = "Objetos", en = "Items" },
		col_total = { es = "Total", en = "Total" },
		col_rate = { es = "Oro por hora", en = "Gold per hour" },
		month_1 = { es = "ene", en = "Jan" },
		month_2 = { es = "feb", en = "Feb" },
		month_3 = { es = "mar", en = "Mar" },
		month_4 = { es = "abr", en = "Apr" },
		month_5 = { es = "may", en = "May" },
		month_6 = { es = "jun", en = "Jun" },
		month_7 = { es = "jul", en = "Jul" },
		month_8 = { es = "ago", en = "Aug" },
		month_9 = { es = "sep", en = "Sep" },
		month_10 = { es = "oct", en = "Oct" },
		month_11 = { es = "nov", en = "Nov" },
		month_12 = { es = "dic", en = "Dec" },
		empty = { es = "Sin sesiones de Farm en este periodo", en = "No farm sessions in this period" },
		unnamed = { es = "Objeto sin nombre", en = "Unnamed item" },
		item_qty = { es = "×%d", en = "×%d" },
		tip_expand = { es = "Expandir", en = "Expand" },
		sessions_one = { es = "%d sesión", en = "%d session" },
		sessions_many = { es = "%d sesiones", en = "%d sessions" },
		tip_collapse = { es = "Contraer", en = "Collapse" },
	})
	-- The label of the farming tab in the accounting Dashboard (the Dashboard shows its tabs from the registry below).
	Agio.Strings.Register("accounting_farm", {
		tab = { es = "Farm", en = "Farming" },
	})
end

-- The Farming tab of the accounting Dashboard: the farm sessions of the period, newest first, each one a row of the grid.
-- A click on a session expands it in place (an accordion) to list its items, grouped by item. The sessions and the
-- period totals come from Agio.FarmHistory; names, icons and qualities come from the core item data (Agio.ItemInfo).
-- The tab exists only while this addon is loaded: it registers itself with the Dashboard at the end of this file, so
-- a Dashboard without the farm addon has its two accounting tabs only.
local FarmTab = {}
Agio.UI.FarmTab = FarmTab

local LocalTime = Agio.LocalTime
local FarmHistory = Agio.FarmHistory
local EVENTS = Agio.Contracts.EVENTS

-- The prototype's sizes at 1000 px: the four cards (97 px, 14 px side padding), the grid panel 16 px under them, and the
-- rows of the grid (30 px) with their 28 px header.
local KPI_H = 97
local function KpiH()
	-- The label and the figure of the card take the skin's sizes (.lb and .kpi .v).
	local h = Agio.Theme.Num("rowh")
	return h < 28 and 93 or (h > 30 and 98 or KPI_H)
end
local SECTION_TOP = 1
local KPI_CARD_GAP = 12 -- between two cards (the prototype's .kpis gap)
local KPI_PAD_X = 14
local KPI_CARDS = 4
local CELL_PAD = 10 -- the prototype's td and th: 10 px on each side
local ICON_BOX = 24 -- the item icon with its quality border (.it)
local ICON_GAP = 8
local ITEM_INDENT = 34 -- the left padding of an item row (.t tr.sub td:first-child)
local ITEM_Y = 3 -- the icon and the name sit over the middle of their row (the line box of .it in its cell)
local MARK_W = 14 -- the room of the expand mark before the date
local MARK_BOX = 18
local MARK_ICON = 12
local HEAD_MIN_H = 28
local ITEM_ROW_MIN = 30 -- under this row height the icon of an item makes its row 1 px taller
local ITEM_MIN_W = 170
local SCROLL_BAR_W = 6
local WHEEL_STEP = 3
local SUB_ALPHA = 0.5 -- an item row: half the side colour over the panel (.t tr.sub td)

-- The grid columns in order. The first one is pinned; the others scroll sideways when they do not fit.
local COLUMNS = {
	{ key = "date", label = "col_date", align = "LEFT" },
	{ key = "character", label = "col_character", align = "LEFT" },
	{ key = "duration", label = "col_duration", align = "RIGHT" },
	{ key = "money", label = "col_money", align = "RIGHT" },
	{ key = "items", label = "col_items", align = "RIGHT" },
	{ key = "total", label = "col_total", align = "RIGHT" },
	{ key = "rate", label = "col_rate", align = "RIGHT" },
}

local function T(key, ...)
	return Agio.Strings.T("dashboard_farm", key, ...)
end

-- The day and month of an instant as the prototype writes them ("15 dic"), from the client's date function.
local function DayMonthText(sec)
	if type(sec) ~= "number" or sec <= 0 or type(_G.date) ~= "function" then
		return ""
	end
	local day = tonumber(_G.date("%d", sec)) or 0
	local month = tonumber(_G.date("%m", sec)) or 0
	if month < 1 or month > 12 then
		return ""
	end
	return tostring(day) .. " " .. T("month_" .. month)
end

-- A duration as the prototype writes it: hours and minutes ("2:35", "11:09"); "" without a number.
local function ClockDuration(seconds)
	local sec = tonumber(seconds)
	if not sec or sec < 0 then
		return ""
	end
	return string.format("%d:%02d", math.floor(sec / 3600), math.floor((sec % 3600) / 60))
end

-- The start of a session as the prototype's date column: the clock for today, "15 dic 09:39" for an earlier day.
local function WhenText(sec)
	local time = LocalTime.TimeText(sec)
	if LocalTime.DayOf(sec) == LocalTime.DayOf(Agio.Client.Time()) then
		return time
	end
	return DayMonthText(sec) .. " " .. time
end


local function Num(v)
	return tonumber(v) or 0
end

-- The name of a character from its registry key ("Name-Realm"); "" when the session has no character.
local function CharacterName(key)
	if type(key) ~= "string" or key == "" then
		return ""
	end
	return key:match("^([^%-]+)") or key
end

-- The class colour of a character of the registry; nil for a character the addon does not know (any more).
local function CharacterColor(key)
	local store = Agio.Characters and Agio.Characters.GetAll and Agio.Characters.GetAll({ includeSelf = true }) or {}
	local name = CharacterName(key)
	local colors = _G.RAID_CLASS_COLORS
	for _, rec in pairs(store) do
		if type(rec) == "table" and rec.class and (rec.name == key or rec.name == name or rec.baseName == name) then
			local c = type(colors) == "table" and colors[rec.class] or nil
			if type(c) == "table" and c.r then
				return c.r, c.g, c.b
			end
		end
	end
	return nil
end

--- The text of every cell of a session row, by column key.
---@param s table a session of Agio.FarmHistory.GetSessions
---@return table<string, string>
function FarmTab.SessionCells(s)
	local started = Num(s.startedAt)
	return {
		date = WhenText(started),
		character = CharacterName(s.character),
		duration = ClockDuration(s.durationSeconds),
		money = Agio.Money.FormatCompact(s.money),
		items = Agio.Money.FormatCompact(s.itemsValue),
		total = Agio.Money.FormatCompact(s.total),
		rate = Agio.Money.FormatCompact(s.goldPerHour),
	}
end

--- The rows of the grid in order: every session, followed by its items when the session is expanded.
---@param sessions table[] sessions of the period, newest first
---@param expanded table<number, boolean> the expanded session ids
---@param itemsOf fun(id: number): table[] the grouped items of a session
---@return table[] rows { kind = "session", session, open } or { kind = "item", session, item }
function FarmTab.FlattenRows(sessions, expanded, itemsOf)
	local out = {}
	for i = 1, #sessions do
		local s = sessions[i]
		local open = expanded[s.id] == true
		out[#out + 1] = { kind = "session", session = s, open = open }
		if open then
			local items = itemsOf(s.id)
			for j = 1, #items do
				out[#out + 1] = { kind = "item", session = s, item = items[j] }
			end
		end
	end
	return out
end

-- Width of a text on one line, measured with a hidden FontString (a stub client has no measurement: 0).
local function TextWidth(fs, text)
	fs:SetWordWrap(false)
	fs:SetText(text or "")
	return Num(fs.GetStringWidth and fs:GetStringWidth())
end

local function TextHeight(fs, text)
	fs:SetText(text or "")
	return Num(fs.GetStringHeight and fs:GetStringHeight())
end

-- The tab's root frame: Refresh redraws the cards and the grid.
---@class FarmTabRoot: Frame
---@field Refresh fun(self: FarmTabRoot)
---@field Subtitle fun(self: FarmTabRoot): string
---@field tourParts table<string, Frame|Frame[]> the zones the guided tour lights (kpis, grid, body)
---@field Count fun(self: FarmTabRoot): number

-- A session or item row of the grid (built by AcquireRow).
---@class FarmTabRow: Button
---@field _bg Texture
---@field _marker AgioIgnoreButton the expand / collapse icon of a session row
---@field _rule Texture
---@field _icoBox Frame the item icon with its quality border
---@field _icon Texture
---@field _qty FontString
---@field _pinned FontString
---@field _view Frame the clipped view of the scrolling cells
---@field _cells table<integer, FontString>
---@field _sessionId string|nil the session a session row shows; nil on an item row
---@field _textRole string|nil the text role the cells carry
---@field _accentDate boolean true on a session row, whose date takes the accent

--- Builds the Farming tab: the four KPI cards of the period, then the session grid. Refresh() reads the period through
--- `cfg.getPeriod` and redraws the tab.
---@param parent Frame
---@param opts table|nil { getPeriod = fun(): string }
---@return FarmTabRoot root with Refresh()
function FarmTab.Create(parent, opts)
	local Theme = Agio.Theme
	local cfg = type(opts) == "table" and opts or {}
	local root = CreateFrame("Frame", nil, parent) ---@cast root FarmTabRoot
	-- The prototype's content starts 6 px under the header line of the window (the .hd block).
	root:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, -SECTION_TOP)
	root:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", 0, 0)

	local expanded = {}
	local rows = {}
	local sessionCount = 0 -- the sessions of the period, for the subtitle and the navigation count
	local rowFrames = {}
	local headers = {}
	local colX, colW = {}, {}
	local fixedW = ITEM_MIN_W
	local hOffset = 0
	local offset = 0
	local rowH, itemRowH = 30, 30
	local headH = HEAD_MIN_H

	-- Hidden FontStrings that only measure: one per role the visible text uses, so the measure follows the text scale.
	local measureCell = Theme.CreateText(root, "cell")
	local measureItem = Theme.CreateText(root, "small", "dim")
	local measureHead = Theme.CreateText(root, "colhead")
	local measureKpiLabel = Theme.CreateText(root, "colhead")
	local measureKpiValue = Theme.CreateText(root, "header", 21)
	for _, fs in ipairs({ measureCell, measureItem, measureHead, measureKpiLabel, measureKpiValue }) do
		fs:Hide()
	end

	-- KPI row: four panels of a label, a value and a hint under it, equal widths.
	local kpi = {}
	-- Each card: its label key and its hint key.
	local kpiDefs = {
		{ "kpi_sessions", "kpi_sessions_hint" },
		{ "kpi_time", "kpi_time_hint" },
		{ "kpi_total", "kpi_total_hint" },
		{ "kpi_rate", "kpi_rate_hint" },
	}
	---@class FarmTabCard: AgioThemeKPI
	---@field _label FontString
	---@field _value FontString
	---@field _hint FontString
	for i = 1, KPI_CARDS do
		-- The shared KPI card of Theme.Panels (the prototype's .kpi): its caption, its semibold 22 px figure and its hint.
		local card = Theme.Panels.CreateKPI(root, "", "0") ---@cast card FarmTabCard
		Theme.Text.Apply(card.value, "header", 21)
		card.sub:SetPoint("RIGHT", card, "RIGHT", -KPI_PAD_X, 0)
		card.sub:SetJustifyH("LEFT")
		card.label:SetText(Theme.Text.Caps(T(kpiDefs[i][1])))
		card.sub:SetText(T(kpiDefs[i][2]))
		card._label, card._value, card._hint = card.label, card.value, card.sub
		kpi[i] = card
	end

	-- Grid panel: a header row and a scrolling body, as the Por objeto grid.
	local gridPanel = CreateFrame("Frame", nil, root)
	Theme.Paint(gridPanel, "panel")

	local header = CreateFrame("Frame", nil, gridPanel)
	-- The grid is one panel: its header sits 1 px inside the border, the rows start under the header (the prototype's .t).
	header:SetPoint("TOPLEFT", 1, -1)
	header:SetPoint("TOPRIGHT", -1, -1)
	Theme.Paint(header, "table.header")

	local headerView = CreateFrame("Frame", nil, header)
	headerView:SetPoint("TOPLEFT", header, "TOPLEFT", fixedW, 0)
	headerView:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 0)
	headerView:SetClipsChildren(true)

	local body = CreateFrame("Frame", nil, gridPanel)
	body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
	body:SetPoint("BOTTOMRIGHT", gridPanel, "BOTTOMRIGHT", -1, 1)
	body:SetClipsChildren(true)
	body:EnableMouseWheel(true)

	local emptyFs = Theme.CreateText(body, "small", "muted")
	emptyFs:SetPoint("CENTER")
	emptyFs:SetText(T("empty"))
	emptyFs:Hide()

	local RenderRows
	local function RowHeightOf(data)
		return data.kind == "item" and itemRowH or rowH
	end
	-- The body is a frame that always exists here, so the bar is always built (the core returns nil only without one).
	local scroll = Agio.UI.CreateSlimScrollBar(body, {
		width = SCROLL_BAR_W,
		onScroll = function(off)
			offset = math.floor(off + 0.5)
			if RenderRows then
				RenderRows()
			end
		end,
	}) ---@cast scroll AgioSlimScrollBar
	scroll:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, 0)
	scroll:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)

	local PlaceHeader
	local hbar = Agio.UI.GridHScroll.CreateBar(gridPanel, {
		onScroll = function(off)
			hOffset = off
			if PlaceHeader then
				PlaceHeader()
			end
			if RenderRows then
				RenderRows()
			end
		end,
	})
	hbar:SetPoint("BOTTOMLEFT", gridPanel, "BOTTOMLEFT", 4, 4)
	hbar:SetPoint("BOTTOMRIGHT", gridPanel, "BOTTOMRIGHT", -4, 4)

	-- Header cells: the pinned one on the header itself, the others in the clipped header view.
	---@class FarmTabHeaderCell: Frame
	---@field _label FontString
	for c = 1, #COLUMNS do
		local cell = CreateFrame("Frame", nil, c == 1 and header or headerView) --[[@as FarmTabHeaderCell]]
		cell._label = Theme.CreateText(cell, "colhead")
		cell._label:SetPoint("LEFT", cell, "LEFT", CELL_PAD, 0)
		cell._label:SetPoint("RIGHT", cell, "RIGHT", -CELL_PAD, 0)
		cell._label:SetJustifyH(COLUMNS[c].align)
		cell._label:SetText(T(COLUMNS[c].label))
		headers[c] = cell
	end

	-- Places the header cells at the current horizontal offset.
	PlaceHeader = function()
		for c = 1, #COLUMNS do
			local cell = headers[c]
			cell:ClearAllPoints()
			cell:SetSize(colW[c] or 0, headH)
			if c == 1 then
				cell:SetPoint("LEFT", header, "LEFT", 0, 0)
			else
				cell:SetPoint("LEFT", headerView, "LEFT", Agio.UI.GridHScroll.CellX(colX[c], fixedW, hOffset), 0)
			end
		end
	end

	-- Expands or collapses a session row (the row click and its marker both come here).
	local function ToggleSession(id)
		expanded[id] = (not expanded[id]) or nil
		root:Refresh()
	end

	-- A row: a click on a session expands or collapses it. The pinned cell is the date (session) or the icon and name
	-- (item); the others are text cells in the clipped view.
	local function AcquireRow(i)
		local row = rowFrames[i]
		if row then
			return row
		end
		row = CreateFrame("Button", nil, body) ---@cast row FarmTabRow
		row:RegisterForClicks("LeftButtonUp")
		row._bg = row:CreateTexture(nil, "BACKGROUND")
		row._bg:SetAllPoints()
		-- The expand / collapse marker of a session: the core plus / minus icon control, in the slot of an item's icon
		-- (hidden on item rows). The game font has no arrow glyphs, so the marker is an icon, never a text character.
		local marker = Agio.Kit.CreateIgnoreButton(row, MARK_BOX, T("tip_expand"), function()
			if row._sessionId then
				ToggleSession(row._sessionId)
			end
		end, { iconName = "plus", iconSize = MARK_ICON, restAlpha = 1, hoverAlpha = 1, glow = 0 }) ---@cast marker AgioIgnoreButton
		row._marker = marker
		row._marker:SetPoint("CENTER", row, "LEFT", CELL_PAD + 4, 0)
		row._marker:Hide()
		row._rule = row:CreateTexture(nil, "ARTWORK")
		row._rule:SetHeight(1)
		row._rule:SetPoint("BOTTOMLEFT", 0, 0)
		row._rule:SetPoint("BOTTOMRIGHT", 0, 0)
		row._icoBox = CreateFrame("Frame", nil, row)
		row._icoBox:SetSize(ICON_BOX, ICON_BOX)
		row._icoBox:SetPoint("LEFT", row, "LEFT", ITEM_INDENT, ITEM_Y)
		row._icon = row._icoBox:CreateTexture(nil, "ARTWORK")
		row._icon:SetPoint("TOPLEFT", 1, -1)
		row._icon:SetPoint("BOTTOMRIGHT", -1, 1)
		row._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		Theme.PaintItemIcon(row._icoBox, nil, row._icon)
		row._pinned = Theme.CreateText(row, "cell")
		row._pinned:SetJustifyH("LEFT")
		row._pinned:SetWordWrap(false)
		row._qty = Theme.CreateText(row, "small", "muted")
		row._qty:SetPoint("LEFT", row._pinned, "RIGHT", ICON_GAP, 0)
		row._qty:SetWordWrap(false)
		row._view = CreateFrame("Frame", nil, row)
		row._view:SetClipsChildren(true)
		row._cells = {}
		for c = 2, #COLUMNS do
			local fs = Theme.CreateText(row._view, "cell")
			fs:SetJustifyH(COLUMNS[c].align)
			fs:SetWordWrap(false)
			row._cells[c] = fs
		end
		row:SetScript("OnClick", function(self)
			if self._sessionId then
				ToggleSession(self._sessionId)
			end
		end)
		rowFrames[i] = row
		-- The date of a session row is the accent: a palette change repaints it at once (item rows keep their colour).
		Agio.Theme.OnChange(function()
			if row._accentDate then
				local a = Theme.Token("acc")
				row._pinned:SetTextColor(a[1], a[2], a[3], 1)
			end
		end)
		return row
	end

	-- The name, icon and quality of an item come from the core item data.
	local function StyleItemIcon(row, itemKey)
		local info = Agio.ItemInfo
		local icon = info and info.ResolveIcon and info.ResolveIcon(itemKey) or nil
		local quality = info and info.Quality and info.Quality(itemKey) or nil
		if icon then
			row._icon:SetTexture(icon)
			row._icon:Show()
		else
			row._icon:Hide()
		end
		Theme.PaintItemIcon(row._icoBox, quality)
		return quality
	end

	-- Text of the cells of a row, and the pinned cell (with its icon for an item).
	local function Paint(row, data, index)
		local C = { dim = Theme.Token("dim"), text = Theme.Token("text"), accent = Theme.Token("acc") }
		local isItem = data.kind == "item"
		if isItem then
			local side = Theme.Token("side")
			Theme.Color(row._bg, "fill", side[1], side[2], side[3], (side[4] or 1) * SUB_ALPHA)
		else
			Theme.Stripe(row._bg, index % 2 == 0)
		end
		Theme.Color(row._rule, "rule", 1, 1, 1, 1)
		row._sessionId = nil
		row._accentDate = false
		local cells = {}
		local pr, pg, pb = C.text[1], C.text[2], C.text[3]
		if data.kind == "session" then
			local s = data.session
			row._sessionId = s.id
			row._accentDate = true
			local texts = FarmTab.SessionCells(s)
			row._icoBox:Hide()
			row._qty:SetText("")
			local glyph = data.open and "minus" or "plus"
			Agio.Theme.Icons.Bind(row._marker._icon, glyph, "acc")
			Agio.Theme.Icons.Bind(row._marker._glowTex, glyph)
			row._marker._tooltip = T(data.open and "tip_collapse" or "tip_expand")
			row._marker:Show()
			row._pinned:ClearAllPoints()
			row._pinned:SetPoint("LEFT", row, "LEFT", CELL_PAD + MARK_W, -1)
			row._pinned:SetText(texts.date)
			pr, pg, pb = C.accent[1], C.accent[2], C.accent[3]
			for c = 2, #COLUMNS do
				cells[c] = texts[COLUMNS[c].key]
			end
		else
			local it = data.item
			local quality = StyleItemIcon(row, it.itemKey)
			row._marker:Hide()
			row._icoBox:Show()
			row._pinned:ClearAllPoints()
			row._pinned:SetPoint("LEFT", row._icoBox, "RIGHT", ICON_GAP, -1)
			local itemKey, qty = it.itemKey, it.qty
			-- The pinned cell is a render: the name (or the unnamed fallback) follows the language.
			Agio.Theme.Text.SetComposed(row._pinned, function()
				return (Agio.ItemInfo and Agio.ItemInfo.Name and Agio.ItemInfo.Name(itemKey)) or T("unnamed")
			end)
			row._qty:SetText(T("item_qty", Num(qty)))
			if quality ~= nil then
				pr, pg, pb = Theme.QualityColor(quality)
			end
			cells[5] = Agio.Money.FormatCompact(it.value)
		end
		-- The size of the row's text: the cell role for a session, 12 px for its items.
		local role, size = "cell", nil
		if isItem then
			role, size = "small", "dim"
		end
		if row._textRole ~= role then
			row._textRole = role
			Theme.Text.Apply(row._pinned, role, size)
			for c = 2, #COLUMNS do
				Theme.Text.Apply(row._cells[c], role, size)
			end
		end
		row._pinned:SetTextColor(pr, pg, pb, 1)
		if isItem then
			local room = fixedW - CELL_PAD - ITEM_INDENT - ICON_BOX - 2 * ICON_GAP - (Theme.MeasureText(row._qty) or 0)
			Theme.Text.Fit(row._pinned, row._pinned:GetText() or "", math.max(1, room))
			row._pinned:SetWidth(math.max(1, math.min(room, Theme.MeasureText(row._pinned) or room)))
		else
			row._pinned:SetWidth(math.max(1, fixedW - 2 * CELL_PAD - MARK_W))
		end
		for c = 2, #COLUMNS do
			local fs = row._cells[c]
			fs:ClearAllPoints()
			fs:SetPoint("LEFT", row._view, "LEFT", Agio.UI.GridHScroll.CellX(colX[c], fixedW, hOffset) + CELL_PAD, isItem and 1 or -1)
			fs:SetWidth(math.max(1, colW[c] - 2 * CELL_PAD))
			fs:SetText(cells[c] or "")
			local cell = isItem and C.dim or C.text
			fs:SetTextColor(cell[1], cell[2], cell[3], 1)
		end
		if not isItem then
			local r, g, b = CharacterColor(data.session.character)
			if r then
				row._cells[2]:SetTextColor(r, g, b, 1)
			end
		end
	end

	RenderRows = function()
		local boxH = math.max(rowH, body:GetHeight() or 200)
		local total = #rows
		-- The rows have two heights, so the last offset is the first one whose rows down to the end fit the box.
		local maxOffset, sum = total, 0
		while maxOffset > 0 and sum + RowHeightOf(rows[maxOffset]) <= boxH do
			sum = sum + RowHeightOf(rows[maxOffset])
			maxOffset = maxOffset - 1
		end
		maxOffset = total > 0 and math.min(maxOffset, total - 1) or 0
		scroll:SetRange(total, total - maxOffset)
		offset = math.max(0, math.min(offset, scroll:GetMaxOffset()))
		emptyFs:SetShown(total == 0)
		local rightPad = maxOffset > 0 and -SCROLL_BAR_W or 0
		local y, visibleCount = 0, 0
		while y < boxH and offset + visibleCount < total do
			visibleCount = visibleCount + 1
			local i = visibleCount
			local dataIdx = offset + i
			local data = rows[dataIdx]
			local h = RowHeightOf(data)
			do
				local row = AcquireRow(i)
				row:ClearAllPoints()
				row:SetHeight(h)
				row:SetPoint("TOPLEFT", body, "TOPLEFT", 0, -y)
				row:SetPoint("TOPRIGHT", body, "TOPRIGHT", rightPad, -y)
				row._view:ClearAllPoints()
				row._view:SetPoint("TOPLEFT", row, "TOPLEFT", fixedW, 0)
				row._view:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)
				Paint(row, data, dataIdx)
				row:Show()
			end
			y = y + h
		end
		for i = visibleCount + 1, #rowFrames do
			rowFrames[i]:Hide()
		end
	end

	-- Re-measures the visible text and places the grid: after each refresh, resize and font change.
	local function Layout()
		local w = root:GetWidth() or 900
		local kpiW = math.max(1, w - (KPI_CARDS - 1) * KPI_CARD_GAP)
		local cardW = math.floor(kpiW / KPI_CARDS)
		for i = 1, KPI_CARDS do
			local card = kpi[i]
			card:ClearAllPoints()
			card:SetSize(cardW, KpiH())
			card._label:SetText(Theme.Text.Caps(T(kpiDefs[i][1])))
			card:SetPoint("TOPLEFT", root, "TOPLEFT", (i - 1) * (cardW + KPI_CARD_GAP), 0)
		end
		-- The grid is under the cards by the variation's gap; the content starts 1 px under the heading (SECTION_TOP).
		gridPanel:ClearAllPoints()
		gridPanel:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -(KpiH() + Theme.Num("gap") + 1))
		gridPanel:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", 0, 0)

		-- Columns: the natural width of every column (its header or any of its cells), and the excess of the panel shared
		-- in proportion, as the prototype's HTML table does. When they do not fit, all but the first scroll sideways.
		local cellTexts, itemNameW = {}, 0
		for r = 1, #rows do
			local data = rows[r]
			if data.kind == "session" then
				cellTexts[#cellTexts + 1] = FarmTab.SessionCells(data.session)
			else
				local name = (Agio.ItemInfo and Agio.ItemInfo.Name and Agio.ItemInfo.Name(data.item.itemKey)) or T("unnamed")
				itemNameW = math.max(itemNameW, ITEM_INDENT + ICON_BOX + 2 * ICON_GAP
					+ TextWidth(measureItem, name) + TextWidth(measureItem, T("item_qty", Num(data.item.qty))))
			end
		end
		for c = 1, #COLUMNS do
			local key = COLUMNS[c].key
			local maxW = TextWidth(measureHead, headers[c]._label:GetText() or "") 
			for i = 1, #cellTexts do
				local cellW = TextWidth(measureCell, cellTexts[i][key])
				if cellW > maxW then
					maxW = cellW
				end
			end
			colW[c] = maxW + 2 * CELL_PAD + (c == 1 and MARK_W or 0)
		end
		colW[1] = math.max(colW[1], itemNameW)
		-- The rows take the variation's height; an item's row is never lower than its 24 px icon with its line.
		local contentH = TextHeight(measureCell, "Ag")
		rowH = math.max(Theme.Num("rowh"), math.ceil(contentH + 8))
		itemRowH = rowH < ITEM_ROW_MIN and rowH + 1 or rowH
		local rowsH = 0
		for r = 1, #rows do
			rowsH = rowsH + RowHeightOf(rows[r])
		end
		local overflow = rowsH > (body:GetHeight() or 0)
		local tableW = math.max(1, w - 2 - (overflow and SCROLL_BAR_W or 0))
		local natural = 0
		for c = 1, #COLUMNS do
			natural = natural + colW[c]
		end
		if natural <= tableW then
			colW = Theme.Table.ShareWidth(colW, tableW)
		else
			for c = 1, #COLUMNS do
				colW[c] = math.ceil(colW[c])
			end
		end
		local scrollWidths, scrollW = {}, 0
		for c = 2, #COLUMNS do
			scrollWidths[#scrollWidths + 1] = colW[c]
			scrollW = scrollW + colW[c]
		end
		local plan = Agio.UI.GridHScroll.Plan(natural <= tableW and colW[1] or math.max(ITEM_MIN_W, colW[1]), scrollWidths, tableW)
		Agio.UI.GridHScroll.Report("farm", plan)
		fixedW = plan.fixedW
		colW[1] = fixedW
		hOffset = Agio.UI.GridHScroll.ClampOffset(hOffset, plan.maxOffset)
		hbar:SetRange(scrollW, plan.viewW)
		hbar:SetOffset(hOffset, true)
		hbar:SetShown(not plan.fits)
		body:ClearAllPoints()
		body:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, 0)
		body:SetPoint("BOTTOMRIGHT", gridPanel, "BOTTOMRIGHT", -1, plan.fits and 1 or (1 + Agio.UI.GridHScroll.BAR_H + 4))
		colX[1] = 0
		for c = 2, #COLUMNS do
			colX[c] = colX[c - 1] + colW[c - 1]
		end
		headerView:ClearAllPoints()
		headerView:SetPoint("TOPLEFT", header, "TOPLEFT", fixedW, 0)
		headerView:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, 0)

		local headTextH = 0
		for c = 1, #COLUMNS do
			local h = TextHeight(measureHead, headers[c]._label:GetText() or "")
			if h > headTextH then
				headTextH = h
			end
		end
		headH = math.max(HEAD_MIN_H, math.ceil(headTextH + 8))
		header:SetHeight(headH)
		PlaceHeader()

		RenderRows()
	end

	--- Redraws the KPI cards and the grid of the period.
	function root:Refresh()
		local period = (type(cfg.getPeriod) == "function" and cfg.getPeriod()) or "30D"
		local summary = FarmHistory.GetPeriodSummary(period)
		kpi[1]._value:SetText(tostring(Num(summary.sessions)))
		kpi[2]._value:SetText(ClockDuration(summary.durationSeconds))
		kpi[3]._value:SetText(Agio.Money.FormatCompact(summary.total))
		kpi[4]._value:SetText(Agio.Money.FormatCompact(summary.averageGoldPerHour))
		local sessions = FarmHistory.GetSessions(period)
		sessionCount = #sessions
		rows = FarmTab.FlattenRows(sessions, expanded, function(id)
			return FarmHistory.GetSessionItems(id)
		end)
		Layout()
		Agio.Log("debug", "farm", "farm.tab.refresh", "Farming tab refreshed", {
			period = period,
			sessions = #sessions,
			rows = #rows,
		})
	end

	--- The subtitle of the window: the number of sessions of the period (the Dashboard's header and the Farm tab share it).
	---@return string
	function root:Subtitle()
		if sessionCount == 1 then
			return T("sessions_one", sessionCount)
		end
		return T("sessions_many", sessionCount)
	end

	--- The number of sessions of the period, for the navigation's count.
	---@return number
	function root:Count()
		-- Read from the store: the navigation asks for the count when it is built, before the tab has been drawn.
		local period = (type(cfg.getPeriod) == "function" and cfg.getPeriod()) or "30D"
		return #FarmHistory.GetSessions(period)
	end

	root:SetScript("OnSizeChanged", function()
		if root:IsShown() then
			Agio.Theme.Window.Resized(root, "farm.tab", Layout)
		end
	end)
	body:SetScript("OnSizeChanged", function()
		if root:IsShown() then
			Agio.Theme.Window.Resized(root, "farm.tab", Layout)
		end
	end)
	body:SetScript("OnMouseWheel", function(_, delta)
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			hbar:SetOffset(hbar:GetOffset() - (delta * Agio.UI.GridHScroll.WHEEL_STEP))
			return
		end
		if scroll:GetMaxOffset() <= 0 then
			return
		end
		scroll:SetOffset(scroll:GetOffset() - (delta * WHEEL_STEP))
	end)

	local function LayoutShown()
		if root:IsShown() then
			Layout()
		end
	end
	Theme.OnFontsChanged(LayoutShown)
	Theme.OnChange(LayoutShown)

	-- The prices of the player's own house value the loot: a new one values the running session again.
	Agio.PriceFeed.Subscribe("farm.tab", {
		frame = root,
		usesHouse = function(houseKey)
			return houseKey == Agio.AH.PlayerHouseKey()
		end,
		interval = 0.5,
		onChange = Agio.FarmSession.RevalueItems,
	})

	if Agio.Events and Agio.Events.On then
		Agio.Events.On(EVENTS.FARM_SESSION_CHANGED, function()
			if root:IsShown() then
				root:Refresh()
			end
		end)
		Agio.Events.On(EVENTS.ITEM_INFO_LOADED, function()
			if root:IsShown() and #rows > 0 then
				RenderRows()
			end
		end)
	end

	-- The zones the guided tour lights (Agio.Tour): the four cards, the sessions grid and its open rows.
	root.tourParts = { kpis = kpi, grid = gridPanel, body = body }
	return root
end

-- The tab joins the accounting Dashboard while this addon is loaded. A Dashboard without the registry (or not loaded) gets no
-- farming tab, and its two accounting tabs are unchanged.
local Dashboard = Agio.UI and Agio.UI.DashboardFrame
if Dashboard and type(Dashboard.RegisterTab) == "function" then
	Dashboard.RegisterTab({
		key = "farm",
		label = function()
			return Agio.Strings.T("accounting_farm", "tab")
		end,
		build = function(host, ctx)
			return FarmTab.Create(host, ctx)
		end,
	})
end

return FarmTab
