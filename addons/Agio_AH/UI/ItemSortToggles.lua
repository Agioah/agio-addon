-- ItemSortToggles: the sort toggle of an item list, "Precio". It is small muted text in the header line of the list,
-- like a column header: no frame and no background. Its label is right-aligned at the offset the owner sets
-- (SetRightOffset), so it sits over its column. Left of the label an indicator slot is always reserved, so the label
-- never moves: a dim dash while the list keeps its order, the sort arrow (up for ascending, down for descending) when
-- it is active. A click cycles ascending, descending and off (Agio.MODULES.ItemListSort.Cycle); hovering brightens the
-- text and shows a tooltip with the state. The widget draws the state it is given (SetState) and reports the next one
-- (opts.onChange); the view that owns the list keeps the state, for the session only. A list with two sortable columns
-- (Precio and %MKT) has one toggle per column, and the view keeps a single state drawn on the toggle it belongs to.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

Agio.Strings.Register("ahsort", {
	label_price = { es = "Precio", en = "Price" },
	tip_price_off = { es = "Ordenar por precio", en = "Sort by price" },
	tip_price_asc = { es = "Precio: de menor a mayor", en = "Price: low to high" },
	tip_price_desc = { es = "Precio: de mayor a menor", en = "Price: high to low" },
	label_mkt = { es = "%MKT", en = "%MKT" },
	tip_mkt_off = { es = "Ordenar por %MKT", en = "Sort by %MKT" },
	tip_mkt_asc = { es = "%MKT: de menor a mayor", en = "%MKT: low to high" },
	tip_mkt_desc = { es = "%MKT: de mayor a menor", en = "%MKT: high to low" },
})

--- The text of a key in the namespace of the toggle (opts.ns, "ahsort" by default).
local function Text(ns, key)
	return Agio.Strings.T(ns, key)
end

local FONT_SIZE = 9
local PAD = 6 -- click area beyond the label and the indicator, on the left
local ROW_H = 16
local INDICATOR_SIZE = 8
local INDICATOR_GAP = 3
local INDICATOR_SLOT = INDICATOR_SIZE + INDICATOR_GAP -- reserved in every state
local DASH_ALPHA = 0.5
local DEFAULT_RIGHT = -5 -- the label's right edge from the bar's right edge, where the Sell list has it

---@class TWItemSortToggles
local ItemSortToggles = {}
Agio.UI.ItemSortToggles = ItemSortToggles

--- Tooltip: the state it names when active, the action it starts when off. `prefix` names the column ("price", "mkt").
---@param state table
---@param prefix string
---@param ns string the namespace of the texts
---@return string
local function Tip(state, prefix, ns)
	if state.dir then
		return Text(ns, "tip_" .. prefix .. "_" .. state.dir)
	end
	return Text(ns, "tip_" .. prefix .. "_off")
end

--- The width a toggle takes for a label of `labelWidth` pixels: the label plus the reserved indicator slot and the click
--- area. A column that holds a toggle reserves this width (the view measures its label with it).
---@param labelWidth number
---@return number
function ItemSortToggles.Width(labelWidth)
	return labelWidth + INDICATOR_SLOT + PAD
end

--- A sort toggle of an item list (Precio or %MKT): a button with its label, its sort arrow and its state marks.
---@class AHSortToggle: Button
---@field _sortToggle boolean
---@field _sortBy string
---@field _label FontString
---@field _arrow Texture
---@field _arrowDir string|nil
---@field _dashShown boolean
---@field _hover boolean

---@param parent Frame
---@param opts table|nil { onChange: fun(state: table), prefix: string|nil ("price" by default, "mkt" for the market
---  column), labelKey: string|nil (the label's key in ahsort, "label_price" by default), ns: string|nil (the namespace of
---  the label and tips, "ahsort" by default), align: "left"|nil (a column that starts at its left edge: SetLeftOffset) }
---@return table W { frame: Frame, SetState: fun(state: table), SetRightOffset: fun(offset: number), SetLeftOffset: fun(offset: number) }
function ItemSortToggles.Create(parent, opts)
	local ItemListSort = Agio.MODULES.ItemListSort
	local Theme = Agio.Theme
	local W = {}
	local state = ItemListSort.NewState()
	local rightOffset = DEFAULT_RIGHT
	local leftOffset = 0
	local leftAligned = opts ~= nil and opts.align == "left"
	local prefix = (opts and opts.prefix) or "price"
	local labelKey = (opts and opts.labelKey) or "label_price"
	local ns = (opts and opts.ns) or "ahsort"

	local bar = CreateFrame("Frame", nil, parent)
	bar:SetHeight(ROW_H)
	W.frame = bar

	local btn = CreateFrame("Button", nil, bar)
	---@cast btn AHSortToggle
	btn:SetHeight(ROW_H)
	btn._sortToggle = true -- the smoke run finds the toggle through it
	btn._sortBy = prefix -- "price" or "mkt": the column the toggle sorts
	btn._label = Theme.CreateText(btn, "dim", FONT_SIZE)
	btn._label:SetWordWrap(false)
	W.button = btn -- the layout checks read where the toggle sits (its right edge is its column's)

	-- The indicator is a bundled icon (the client font has no arrow glyphs): the sort arrow, or the dash of the minus icon.
	btn._arrow = btn:CreateTexture(nil, "ARTWORK")
	btn._arrow:SetSize(INDICATOR_SIZE, INDICATOR_SIZE)

	-- The button is as wide as its label plus the reserved indicator slot, and its right edge sits at the offset, so
	-- the label keeps its place whatever the state. The view reads the offset; nothing else is measured.
	local function Relayout()
		local labelW = Theme.MeasureText(btn._label, 40) or 40
		btn._label:ClearAllPoints()
		btn._arrow:ClearAllPoints()
		btn:SetWidth(labelW + INDICATOR_SLOT + PAD)
		btn:ClearAllPoints()
		if leftAligned then
			-- The indicator slot comes first, then the label: the column starts at the left offset.
			btn:SetPoint("LEFT", bar, "LEFT", leftOffset, 0)
			btn._arrow:SetPoint("LEFT", btn, "LEFT", 0, 0)
			btn._label:SetPoint("LEFT", btn, "LEFT", INDICATOR_SLOT, 0)
		else
			btn._label:SetPoint("RIGHT", btn, "RIGHT", 0, 0)
			btn._arrow:SetPoint("RIGHT", btn._label, "LEFT", -INDICATOR_GAP, 0)
			btn:SetPoint("RIGHT", bar, "RIGHT", rightOffset, 0)
		end
	end

	local function Render()
		btn._label:SetText(Text(ns, labelKey))
		btn._arrowDir = state.dir
		btn._dashShown = state.dir == nil
		if state.dir then
			btn._arrow:SetTexture(Agio.Kit.Icons.sort_arrow)
			-- The bundled arrow points down; flip it for ascending.
			if state.dir == "asc" then
				btn._arrow:SetTexCoord(0, 1, 1, 0)
			else
				btn._arrow:SetTexCoord(0, 1, 0, 1)
			end
			btn._arrow:SetAlpha(1)
		else
			btn._arrow:SetTexture(Agio.Kit.Icons.minus)
			btn._arrow:SetTexCoord(0, 1, 0, 1)
			btn._arrow:SetAlpha(DASH_ALPHA)
		end
		-- The muted column-header colour; only the indicator tells the active state apart.
		Theme.Text.Apply(btn._label, btn._hover and "text" or "dim", FONT_SIZE)
		Relayout()
	end

	btn:SetScript("OnClick", function()
		local nextState = ItemListSort.Cycle(state)
		W.SetState(nextState)
		if opts and opts.onChange then
			opts.onChange(nextState)
		end
	end)
	btn:SetScript("OnEnter", function(self)
		btn._hover = true
		Theme.Text.Apply(btn._label, "text", FONT_SIZE)
		local tip = _G.GameTooltip
		if tip then
			tip:SetOwner(self, "ANCHOR_TOP")
			tip:SetText(Tip(state, prefix, ns), 1, 1, 1, 1, true)
			tip:Show()
		end
	end)
	btn:SetScript("OnLeave", function()
		btn._hover = false
		Theme.Text.Apply(btn._label, "dim", FONT_SIZE)
		if _G.GameTooltip then
			_G.GameTooltip:Hide()
		end
	end)

	--- Draws the state of the list the toggle belongs to.
	---@param nextState table
	function W.SetState(nextState)
		state = nextState
		Render()
	end

	--- Places the label's right edge `offset` pixels from the right edge of the bar (negative, inwards).
	---@param offset number
	function W.SetRightOffset(offset)
		rightOffset = offset
		Relayout()
	end

	--- Places the left edge of an `align = "left"` toggle `offset` pixels from the left edge of the bar.
	---@param offset number
	function W.SetLeftOffset(offset)
		leftOffset = offset
		Relayout()
	end

	Theme.OnFontsChanged(Render)
	Render()
	return W
end

return ItemSortToggles
