local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- Agio.UI.AccountingTable: the table of the accounting sections (Movimientos and Objetos). A header row sorts by its column
-- (a second click reverses it), a row is selected by a click, and the rows are drawn only while they are in view, so a long
-- ledger costs no more than a screen of frames. The columns say how a cell reads and which tone it has; the table holds
-- no figure itself. Pure layout: the rows come from the caller (SetRows).
--
-- A column is as wide as its content; the columns share the room that is left, and scroll sideways when they do not fit.
--
-- column = { key, label, align ("LEFT" | "RIGHT"), gridKey, text = fun(row): string, sortValue = fun(row): number|string|nil,
--            tone = fun(row): "good" | "bad" | "warn" | "neutral" | nil, badge = fun(row): tone (the text sits in a pill of that
--            tone, the prototype's badge), rgb = fun(row): r, g, b | nil (an explicit text colour, e.g. an item quality),
--            strong = true for a value cell (the prototype's semibold figure: the "tab" font at the cell size),
--            maxWidth = px | nil (the widest the column takes, padding included: the prototype's max-width),
--            minWidth = px | nil (when the columns do not fit, this column gives way first, down to this width, before the
--            table scrolls sideways; the columns after it stay in view),
--            tip = fun(): string | nil (the header tooltip, "<name>: <meaning>" (Kit.ColumnTipText), read on each hover; nil: none) }
-- With `grid` (a core grid id, Core/GridColumns.lua) the alignment of a column comes from that grid's configuration: the
-- column's `gridKey` (or its `key`) names the column in the grid's catalog. Without it, `align` is the alignment.

local Table = {}
Agio.UI.AccountingTable = Table

-- The row height is the variation's --rowh (Theme.Num "rowh", 30 px in Noche); it is read at each layout, so a change of
-- variation lays the rows out again through Theme.OnChange.
local ROW_H_FALLBACK = 30
local function RowH()
	local h = Agio.Theme.Num("rowh")
	return (type(h) == "number" and h > 0) and h or ROW_H_FALLBACK
end
local HEAD_H = 28 -- the prototype's header height
local PAD = 10 -- the prototype's td and th: 10 px on each side
local CELL_Y = -1 -- the text sits on the prototype's line
local BADGE_H = 16
local BADGE_PAD = 7
local SCROLL_W = 6
local CELL_MAX_W = 260 -- the prototype's td max-width (280) less its padding
local MEASURED_ROWS = 200 -- a long ledger is measured by its first rows
local MARK_W = 12 -- the room of the sort mark in a header cell
local CELL_SIZE = 12 -- the base size of the "cell" text role (Theme/Text.lua), the body cell of the prototype's td

---@class AccountingHeadButton: Button
---@field _label FontString
---@field _sortIcon Texture
---@field _hover boolean|nil

---@class AccountingCell: FontString
---@field _strong boolean|nil

---@class AccountingRowFrame: Button
---@field _cells AccountingCell[]
---@field _badges Frame[]
---@field _rule Texture
---@field _mark Texture
---@field _row integer|nil
---@field _selected boolean
---@field _even boolean
---@field _hover boolean

-- A column label is a string, or a function that returns the translated text (read at each draw, so it follows the language).
-- The justification of a column (LEFT, CENTER or RIGHT): the grid's configured alignment when the table has a grid, else `align`.
local function JustifyOf(tbl, col)
	if tbl._grid and Agio.GridColumns and Agio.GridColumns.AlignOf then
		return Agio.GridColumns.Justify(Agio.GridColumns.AlignOf(tbl._grid, col.gridKey or col.key))
	end
	return col.align == "RIGHT" and "RIGHT" or "LEFT"
end

local function LabelText(col)
	local label = col.label
	if type(label) == "function" then
		return label() or ""
	end
	return label or ""
end

local function Tone(name)
	local C = { dim = Agio.Theme.Token("dim"), text = Agio.Theme.Token("text"), accent = Agio.Theme.Token("acc"), shell = Agio.Theme.Token("shell"), green = Agio.Theme.Token("good"), red = Agio.Theme.Token("bad"), warn = Agio.Theme.Token("warn") }
	if name == "good" then return C.green end
	if name == "bad" then return C.red end
	if name == "warn" then return C.warn end
	if name == "muted" then return Agio.Theme.Token("muted") end
	return C.text
end

--- Creates a table in `parent`. `opts` = { columns, onSelect = fun(row), empty = string, sortKey, sortDesc }.
---@param parent Frame
---@param opts table
---@return table table the table: SetRows, SetSelected, Selected, Refresh and the sort state
function Table.Create(parent, opts)
	local cfg = opts or {}
	local t = { _columns = cfg.columns or {}, _grid = cfg.grid, _rows = {}, _rowKey = nil, _selected = nil, _pool = {}, _sortKey = cfg.sortKey, _sortDesc = cfg.sortDesc ~= false, _hx = 0 }
	local root = CreateFrame("Frame", nil, parent)
	root:SetAllPoints(parent)
	-- The table is one panel (the prototype's .tw ring): the header and the rows sit inside its 1 px border.
	Agio.Theme.Paint(root, "panel")
	t.frame = root
	if Agio.Theme.OnChange then
		Agio.Theme.OnChange(function()
			if t._widths then
				t:Refresh()
			end
		end)
	end

	local head = CreateFrame("Frame", nil, root)
	head:SetPoint("TOPLEFT", root, "TOPLEFT", 1, -1)
	head:SetPoint("TOPRIGHT", root, "TOPRIGHT", -1, -1)
	head:SetHeight(HEAD_H)
	head:SetClipsChildren(true)
	Agio.Theme.Paint(head, "table.header")
	t.head = head

	local body = CreateFrame("Frame", nil, root)
	body:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, 0)
	body:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -1, 1)
	body:SetClipsChildren(true)
	t.body = body

	-- A resize lays the table out again (the widths follow the width of the body).
	body:SetScript("OnSizeChanged", function()
		Agio.Theme.Window.Resized(body, "accounting.table", function()
			t:Refresh()
		end)
	end)

	local emptyText = Agio.Theme.CreateText(body, "small", "muted")
	emptyText:SetPoint("CENTER", body, "CENTER", 0, 0)
	emptyText:SetText(cfg.empty or "")
	emptyText:Hide()
	t.emptyText = emptyText

	local container, scrollFrame, child, scrollBar = Agio.Kit.CreateSlimScrollFrame(body, {
		barWidth = SCROLL_W,
		onScroll = function() t:Draw() end,
	})
	t.scrollFrame = scrollFrame
	t.child = child
	t.scrollBar = scrollBar
	t.container = container
	if container then
		container:SetAllPoints(body)
	end
	if scrollBar then
		-- The bar runs the whole height of the panel, header included (the prototype scrolls the table with its sticky header).
		scrollBar:SetParent(root)
		scrollBar:SetFrameLevel(head:GetFrameLevel() + 5)
		scrollBar:ClearAllPoints()
		scrollBar:SetPoint("TOPRIGHT", root, "TOPRIGHT", -1, -1)
		scrollBar:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", 0, 0)
	end

	-- The bar of the columns, shown only while they are wider than the panel (the prototype's .tw: overflow auto).
	local hbar = Agio.UI.GridHScroll.CreateBar(root, {
		onScroll = function(offset)
			t._hx = offset
			t:Refresh()
		end,
	})
	hbar:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", 1, 1)
	hbar:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -1, 1)
	hbar:Hide()
	t.hbar = hbar

	-- The header cells: one button per column, sorted on click. They are rebuilt when the columns change.
	t._headBtns = {}
	local function MakeHeadButton(i)
		local btn = CreateFrame("Button", nil, head)
		---@cast btn AccountingHeadButton
		local lbl = Agio.Theme.CreateText(btn, "colhead")
		lbl:SetPoint("LEFT", btn, "LEFT", PAD, 0)
		lbl:SetPoint("RIGHT", btn, "RIGHT", -PAD, 0)
		btn._label = lbl
		local mark = btn:CreateTexture(nil, "OVERLAY")
		mark:SetSize(10, 10)
		mark:SetPoint("RIGHT", btn, "RIGHT", -PAD, 0)
		mark:Hide()
		btn._sortIcon = mark
		btn:SetScript("OnClick", function()
			local col = t._columns[i]
			if not col then
				return
			end
			if t._sortKey == col.key then
				t._sortDesc = not t._sortDesc
			else
				t._sortKey = col.key
				t._sortDesc = col.key ~= "name"
			end
			t:Refresh()
		end)
		btn:SetScript("OnEnter", function(self)
			self._hover = true
			t:Refresh()
		end)
		btn:SetScript("OnLeave", function(self)
			self._hover = false
			t:Refresh()
		end)
		-- The header tooltip (the column's full name and what it means), installed after the scripts above: a plain SetScript
		-- would replace the hooked OnEnter. Read on each hover, so a language change needs no rewire.
		Agio.Kit.InstallColumnTip(btn, function()
			local col = t._columns[i]
			return col and col.tip and col.tip() or nil
		end)
		t._headBtns[i] = btn
		return btn
	end
	for i = 1, #t._columns do
		MakeHeadButton(i)
	end

	local function RowValue(row, col)
		if col.sortValue then
			return col.sortValue(row)
		end
		return row[col.key]
	end

	-- Sorted copy of the rows: a missing value goes last in either direction; equal values keep the first row's order.
	local function Sorted(rows)
		local out = {}
		for i = 1, #rows do
			out[i] = rows[i]
		end
		local col = nil
		local columns = t._columns
		for i = 1, #columns do
			if columns[i].key == t._sortKey then
				col = columns[i]
			end
		end
		if not col then
			return out
		end
		local desc = t._sortDesc
		table.sort(out, function(a, b)
			local va, vb = RowValue(a, col), RowValue(b, col)
			if (va == nil) ~= (vb == nil) then
				return va ~= nil
			end
			if va == nil or va == vb then
				return false
			end
			if desc then
				return va > vb
			end
			return va < vb
		end)
		return out
	end

	-- The width each column's content takes: its header (with the sort mark) or its longest cell, and the cell padding.
	local measureHead = Agio.Theme.CreateText(head, "colhead")
	measureHead:Hide()
	local measureCell = Agio.Theme.CreateText(head, "cell")
	measureCell:Hide()
	local measureBadge = Agio.Theme.CreateText(head, "badge")
	measureBadge:Hide()
	local function TextWidth(fs, text)
		fs:SetText(text)
		return Agio.Theme.MeasureText(fs) or 0
	end
	-- The widest a column takes, padding included: its maxWidth, or the prototype's td max-width.
	local function CapOf(col)
		return col.maxWidth or (CELL_MAX_W + 2 * PAD)
	end

	local function NaturalWidths(columns, rows)
		local natural = {}
		for i = 1, #columns do
			local col = columns[i]
			local widest = TextWidth(measureHead, LabelText(col)) + (t._sortKey == col.key and MARK_W or 0)
			for r = 1, math.min(#rows, MEASURED_ROWS) do
				local isBadge = col.badge and col.badge(rows[r])
				local width = TextWidth(isBadge and measureBadge or measureCell, col.text and col.text(rows[r]) or "")
				widest = math.max(widest, width + (isBadge and 2 * BADGE_PAD or 0))
			end
			natural[i] = math.min(widest + 2 * PAD, CapOf(col))
		end
		return natural
	end

	-- Shares the room like an HTML table (Theme.Table.ShareWidth), but a column never grows past its cap: the room it would
	-- take goes to the other columns. Without caps it is ShareWidth itself.
	local function ShareWithin(natural, caps, room)
		local out, free = {}, {}
		for i = 1, #natural do
			free[i] = true
		end
		while true do
			local idx, nat = {}, {}
			for i = 1, #natural do
				if free[i] then
					idx[#idx + 1] = i
					nat[#nat + 1] = natural[i]
				end
			end
			if #idx == 0 then
				return out
			end
			local shares = Agio.Theme.Table.ShareWidth(nat, room)
			local capped = false
			for k = 1, #idx do
				local i = idx[k]
				if caps[i] and shares[k] > caps[i] then
					out[i], free[i] = caps[i], false
					room = room - caps[i]
					capped = true
				end
			end
			if not capped then
				for k = 1, #idx do
					out[idx[k]] = shares[k]
				end
				return out
			end
		end
	end

	-- Lays out the header and the rows for the current width, and redraws the rows in view.
	function t:Refresh()
		local columns = self._columns
		local width = math.max(1, body:GetWidth() - (self.scrollBar and SCROLL_W or 0))
		self._shown = Sorted(self._rows)
		local widths = NaturalWidths(columns, self._shown)
		local contentW = 0
		for i = 1, #widths do
			contentW = contentW + widths[i]
		end
		-- Columns with a minWidth give way first, in column order, down to it: the table scrolls only when they cannot
		-- take the rest. A table that already fits is not changed.
		local excess = contentW - width
		for i = 1, #columns do
			local min = columns[i].minWidth
			if excess > 0 and min and widths[i] > min then
				local give = math.min(excess, widths[i] - min)
				widths[i] = widths[i] - give
				contentW = contentW - give
				excess = excess - give
			end
		end
		local scrolls = contentW > width
		if not scrolls then
			local caps = {}
			for i = 1, #columns do
				caps[i] = columns[i].maxWidth
			end
			widths = ShareWithin(widths, caps, width)
		end
		self._hx = scrolls and Agio.UI.GridHScroll.ClampOffset(self._hx, contentW - width) or 0
		if hbar:IsShown() ~= scrolls then
			hbar:SetShown(scrolls)
			-- The rows stop above the bar. The new height of the body refreshes the table again.
			body:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -1, scrolls and 1 + Agio.UI.GridHScroll.BAR_H or 1)
		end
		hbar:SetRange(contentW, width)
		hbar:SetOffset(self._hx, true)
		local x = -self._hx
		for i = 1, #columns do
			local btn = self._headBtns[i]
			if not btn then
				btn = MakeHeadButton(i)
			end
			btn:Show()
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", head, "TOPLEFT", x, 0)
			btn:SetSize(widths[i], HEAD_H)
			local justify = JustifyOf(self, columns[i])
			local active = self._sortKey == columns[i].key
			Agio.Theme.Text.SetAlign(btn._label, justify)
			btn._label:SetText(LabelText(columns[i]))
			-- The sort mark takes room at the right of the label only while the column is sorted.
			local markW = active and MARK_W or 0
			btn._label:ClearAllPoints()
			btn._label:SetPoint("LEFT", btn, "LEFT", PAD, 0)
			btn._label:SetPoint("RIGHT", btn, "RIGHT", -PAD - markW, 0)
			-- The column header: the prototype th (11 px, weight 600, muted). The role gives the size and the font; the
			-- colour of the state is set after it, because the role's colour form does not take the size.
			Agio.Theme.Text.Apply(btn._label, "colhead")
			local tok = Agio.Theme.Token(active and "acc" or (btn._hover and "text" or "muted"))
			Agio.Theme.SetTextColor(btn._label, tok[1] or tok.r, tok[2] or tok.g, tok[3] or tok.b, tok[4] or tok.a or 1)
			-- The sort mark follows the label at its right, as the prototype's "Ganancia ▼".
			btn._sortIcon:ClearAllPoints()
			btn._sortIcon:SetPoint("RIGHT", btn, "RIGHT", -PAD, 0)
			if active then
				Agio.Theme.Icon(btn._sortIcon, self._sortDesc and "chevron_down" or "chevron_up", "acc")
				btn._sortIcon:Show()
			else
				btn._sortIcon:Hide()
			end
			x = x + widths[i]
		end
		for i = #columns + 1, #self._headBtns do
			self._headBtns[i]:Hide()
		end
		self._widths = widths
		local count = #self._shown
		if child then
			child:SetHeight(math.max(1, count * RowH()))
			child:SetWidth(width)
		end
		if self.scrollBar then
			local viewH = body:GetHeight()
			self.scrollBar:SetRange(count * RowH(), viewH)
		end
		self.emptyText:SetShown(count == 0)
		self:Draw()
	end

	local function PaintRow(r)
		Agio.Theme.Paint(r, "table.row", {
			selected = r._selected == true,
			even = r._even == true,
			hover = r._hover == true,
		})
		local rule = Agio.Theme.Token("rule")
		Agio.Theme.Color(r._rule, "mark", rule[1], rule[2], rule[3], rule[4] or 1)
		local acc = Agio.Theme.Token("acc")
		Agio.Theme.Color(r._mark, "acc", acc[1], acc[2], acc[3], acc[4])
		r._mark:SetShown(r._selected == true)
	end

	local function NewRow()
		local r = CreateFrame("Button", nil, child)
		---@cast r AccountingRowFrame
		r:SetHeight(RowH())
		r._selected, r._even, r._hover = false, false, false
		r._mark = r:CreateTexture(nil, "OVERLAY")
		r._mark:SetWidth(2)
		r._mark:SetPoint("TOPLEFT", r, "TOPLEFT", 0, 0)
		r._mark:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 0, 0)
		r._mark:Hide()
		r._rule = r:CreateTexture(nil, "ARTWORK")
		r._rule:SetHeight(1)
		r._rule:SetPoint("BOTTOMLEFT", r, "BOTTOMLEFT", 0, 0)
		r._rule:SetPoint("BOTTOMRIGHT", r, "BOTTOMRIGHT", 0, 0)
		PaintRow(r)
		r._cells = {}
		r._badges = {}
		r:SetScript("OnEnter", function(self)
			self._hover = true
			PaintRow(self)
		end)
		r:SetScript("OnLeave", function(self)
			self._hover = false
			PaintRow(self)
		end)
		r:SetScript("OnClick", function(self)
			if self._row then
				t:SetSelected(t._rowKey and t._rowKey(self._row) or self._row)
				if cfg.onSelect then
					cfg.onSelect(self._row)
				end
			end
		end)
		return r
	end

	-- The cell FontStrings of a row, created or reused to match the current column count.
	local function EnsureCells(r, count)
		local cells = r._cells
		for c = #cells + 1, count do
			cells[c] = Agio.Theme.CreateText(r, "cell") --[[@as AccountingCell]]
			cells[c]:SetWordWrap(false)
		end
		for c = 1, #cells do
			if c <= count then
				cells[c]:Show()
			else
				cells[c]:SetText("")
				cells[c]:Hide()
			end
		end
	end

	-- The pill of a badge cell: a frame with the tone's background and its text, made once per cell of a row.
	local function BadgeOf(r, c)
		local b = r._badges[c]
		if not b then
			---@class AccountingBadge: Frame
			---@field _label FontString
			b = CreateFrame("Frame", nil, r)
			b._label = Agio.Theme.CreateText(b, "badge")
			b._label:SetPoint("CENTER", b, "CENTER", 0, -1)
			r._badges[c] = b
		end
		return b
	end

	-- Draws the rows in view: the pool is reused, each frame takes the row of its index.
	function t:Draw()
		if not child or not self._widths then
			return
		end
		local columns = self._columns
		local shown = self._shown or {}
		local offset = self.scrollFrame and self.scrollFrame:GetVerticalScroll() or 0
		local viewH = body:GetHeight()
		local first = math.max(1, math.floor(offset / RowH()) + 1)
		local visible = math.ceil(viewH / RowH()) + 1
		local last = math.min(#shown, first + visible)
		local n = 0
		for idx = first, last do
			n = n + 1
			local r = self._pool[n] or NewRow()
			---@cast r AccountingRowFrame
			self._pool[n] = r
			r:ClearAllPoints()
			r:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -(idx - 1) * RowH())
			r:SetPoint("TOPRIGHT", child, "TOPRIGHT", 0, -(idx - 1) * RowH())
			EnsureCells(r, #columns)
			local row = shown[idx]
			r._row = row
			local x = -self._hx
			for c = 1, #columns do
				local col = columns[c]
				local fs = r._cells[c]
				local w = self._widths[c]
				local tone = col.tone and col.tone(row) or "neutral"
				local badgeTone = col.badge and col.badge(row) or nil
				fs:ClearAllPoints()
				if badgeTone then
					-- a badge cell: the text sits in the pill, the plain text stays empty
					local b = BadgeOf(r, c)
					local role = (badgeTone == "good" or badgeTone == "bad" or badgeTone == "warn") and ("badge." .. badgeTone) or "chip"
					Agio.Theme.Paint(b, role)
					local text = col.text and col.text(row) or ""
					b._label:SetText(text)
					local rgb = Tone(badgeTone)
					Agio.Theme.SetTextColor(b._label, rgb[1] or rgb.r or 1, rgb[2] or rgb.g or 1, rgb[3] or rgb.b or 1, 1)
					b:SetSize((Agio.Theme.MeasureText(b._label) or 0) + 2 * BADGE_PAD, BADGE_H)
					b:ClearAllPoints()
					b:SetPoint("LEFT", r, "LEFT", x + PAD, 0)
					b:Show()
					fs:SetText("")
					fs:Hide()
				else
					if r._badges[c] then
						r._badges[c]:Hide()
					end
					fs:Show()
					-- A value cell is semibold (the prototype's figures); the other cells keep the body weight.
					local strong = col.strong == true
					if fs._strong ~= strong then
						fs._strong = strong
						if strong then
							Agio.Theme.Text.Apply(fs, "tab", CELL_SIZE)
						else
							Agio.Theme.Text.Apply(fs, "cell", CELL_SIZE)
						end
					end
					fs:SetWidth(math.max(1, w - 2 * PAD))
					Agio.Theme.Text.SetAlign(fs, JustifyOf(self, col))
					if JustifyOf(self, col) == "RIGHT" then
						fs:SetPoint("RIGHT", r, "LEFT", x + w - PAD, CELL_Y)
					else
						fs:SetPoint("LEFT", r, "LEFT", x + PAD, CELL_Y)
					end
					-- one line: a cell that does not fit ends with an ellipsis (the prototype td: nowrap, text-overflow)
					Agio.Theme.FitText(fs, col.text and col.text(row) or "", w - 2 * PAD)
					local cr, cg, cb = nil, nil, nil
					if col.rgb then
						cr, cg, cb = col.rgb(row)
					end
					if cr then
						Agio.Theme.SetTextColor(fs, cr, cg, cb, 1)
					else
						local rgb = Tone(tone)
						Agio.Theme.SetTextColor(fs, rgb[1] or rgb.r or 1, rgb[2] or rgb.g or 1, rgb[3] or rgb.b or 1, 1)
					end
				end
				x = x + w
			end
			for c = #columns + 1, #r._badges do
				r._badges[c]:Hide()
			end
			r._selected = self._selected ~= nil and (t._rowKey and t._rowKey(row) or row) == self._selected
			r._even = idx % 2 == 0
			r._hover = r.IsMouseOver and r:IsMouseOver() == true or false
			PaintRow(r)
			r:Show()
		end
		for k = n + 1, #self._pool do
			self._pool[k]:Hide()
		end
	end

	--- Replaces the columns of the table at runtime, rebuilding the header and the row cells and redrawing.
	---@param cols table[] { key, label, align, gridKey?, weight, text, sortValue?, tone?, badge?, rgb? }
	function t:SetColumns(cols)
		self._columns = cols or {}
		for i = 1, #self._columns do
			if not self._headBtns[i] then
				MakeHeadButton(i)
			end
		end
		for i = #self._columns + 1, #self._headBtns do
			self._headBtns[i]:Hide()
		end
		self._widths = nil
		self:Refresh()
	end

	--- Replaces the rows. `rowKey(row)` gives the key that identifies a row across refreshes (the selection follows it).
	---@param rows table[]
	---@param rowKey fun(row: table): any|nil
	function t:SetRows(rows, rowKey)
		self._rows = rows or {}
		self._rowKey = rowKey
		self:Refresh()
	end

	--- The selected key (the row's key, or the row itself when no key was given).
	---@param key any
	function t:SetSelected(key)
		self._selected = key
		self:Draw()
	end

	function t:Selected()
		return self._selected
	end

	return t
end
