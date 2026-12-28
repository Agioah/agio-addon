local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- The Professions window, its Ganancia section (the profit advisor): a Theme.Window shell (860 x 580, bounds in
-- Theme.Window.SIZES.advisor) docked to the right of the Blizzard profession window, opened and closed with it. One list
-- of recipes sorted by profit; a click selects a recipe (its side panel: profit, materials, the search in the Auction House)
-- and expands its materials and sub-recipes. The profession picker opens the other professions of the character. Escape
-- does not close it.
local Advisor = {}
Agio.UI.ProfitAdvisor = Advisor

local ROW_H = 24
local LINE_H = 20
local DOCK_OFFSET_X = 66 -- clears the profession icon strip that sits on the right edge of the Blizzard window
local BATCH = 6
local FRAME_NAME = "AgioProfitAdvisor"
local COST_W, SALE_W, PROFIT_W, MKT_W, DAY_W = 92, 92, 104, 54, 62 -- the widths of the prototype's columns (no longer used for layout, see MeasureColumn)
local LAYOUT_KEY = "profAdvisor"
-- The grid's columns: the recipe column is fixed and first; the others are shown or hidden and ordered by the configuration.
-- Their widths are the ones this window always had. The grid is registered in Core/GridColumns.lua before the preference
-- schema below reads its defaults.
local GRID_ID = "prof"
local FIXED_KEY = "recipe"
Agio.GridColumns.Register(GRID_ID, {
	prefKey = "profColumns",
	orderKey = "profColumnOrder",
	alignKey = "profColumnAlign",
	columns = {
		{ key = "recipe", labelKey = "adv_col_recipe", nameKey = "adv_col_recipe_name", helpKey = "adv_col_recipe_help", fixed = true, weight = 2.4 },
		{ key = "cost", labelKey = "adv_col_cost", nameKey = "adv_col_cost_name", helpKey = "adv_col_cost_help", weight = 1.0 },
		{ key = "sale", labelKey = "adv_col_sale", nameKey = "adv_col_sale_name", helpKey = "adv_col_sale_help", weight = 1.0 },
		{ key = "profit", labelKey = "adv_col_profit", nameKey = "adv_col_profit_name", helpKey = "adv_col_profit_help", weight = 1.1 },
		{ key = "mkt", labelKey = "adv_col_mkt", nameKey = "adv_col_mkt_name", helpKey = "adv_col_mkt_help", weight = 0.9 },
		{ key = "perDay", labelKey = "adv_col_perday", nameKey = "adv_col_perday_name", helpKey = "adv_col_perday_help", weight = 0.9 },
	},
})
local COL_W = { cost = COST_W, sale = SALE_W, profit = PROFIT_W, mkt = MKT_W, perDay = DAY_W }
-- The width each shown numeric column takes in the layout pass (ScrollSlots): measured, see MeasureColumn.
local colW = {}
local CELLS_ROW = { cost = true, sale = true, profit = true, mkt = true, perDay = true }
local CELLS_LINE = { cost = true, sale = true }
local CELLS_NONE = {}
-- The grid: the recipe column is pinned on the left and never narrower than RECIPE_MIN_W (a recipe name reads whole); the
-- other columns scroll sideways (GridHScroll) when they do not fit. CELL_GAP separates two columns and ends the last one.
local GridHScroll = Agio.UI.GridHScroll
local RECIPE_MIN_W = 104 -- the prototype cuts a long recipe name with an ellipsis at this width (professions.js)
local CELL_GAP = 6
local ICON_X = 20 -- the recipe icon's left edge, in the list
local GRID_LEFT, GRID_RIGHT = 1, 8 -- the list's inset on the left, and on the right where the vertical bar sits
local GRID_BAR_GAP = 3 -- the space between the horizontal bar and the rows above it
-- The shown movable columns, left to right, read from the saved configuration at each render.
local shownMovable, shownSet = {}, {}
-- The horizontal layout of the last grid pass (ComputeGrid): the pinned width, the width of the scrolling columns, the
-- left edge of each shown column inside them, and the scroll offset (kept by the bar and the wheel).
local gridFixedW = RECIPE_MIN_W
local gridScrollW = 0
local gridColX = {}
local hOffset = 0
local gridBottom = 1 -- the rows' bottom inset in the list box (more while the horizontal bar shows)

local frame = nil
local ui = {}
local rows = {}
local flat = {}
local expanded = nil
local offset = 0
local showAll = false -- session-only working control: known recipes (false) or every recipe (true)
local PRICE_MODE_KEY = "profHubPriceMode"
local priceMode = "min" -- "market" | "min", saved as the preference profHubPriceMode (default min)

--- The saved price mode: "min" (default) or "market"; any other saved value reads as the default.
---@return string
local function StoredPriceMode()
	local cfg = Agio.Config
	if cfg and type(cfg.Get) == "function" and cfg.Get(PRICE_MODE_KEY) == "market" then
		return "market"
	end
	return "min"
end
local searchQuery = "" -- session-only search (trimmed lowercase; the shared item search splits it on ";")
local presets = { rent = false, craft = false, sell = false } -- session-only filter presets (see PassesPresets)
local visibleRecipes = 0 -- the recipe rows the search and the presets let through (the status count)
local selected = nil -- session-only: the recipe whose side panel is shown (a click on its row selects it)
local lastProfession = nil -- the profession the rows were last read for: a change clears the selection and the expansion
local buildToken = 0
local buildDone, buildTotal = 0, 0
local buildOpen = false -- a refresh is building the rows (until its last batch, or until the window closes)
-- The recipes a live price moved, waiting to be rebuilt (Agio.PriceFeed): an ordered list and its set, drained BATCH per frame.
local repriceIDs, repriceSet = {}, {}
local repriceScheduled = false
local repriceReplaced = false -- a visible row was rebuilt since the list was last sorted
local repriceCount = 0 -- rows rebuilt by the current run (for the log)

-- Forgets the live-price work waiting (a full refresh or the close of the window reads every price again).
local function ClearReprice()
	repriceIDs, repriceSet = {}, {}
	repriceReplaced = false
	repriceCount = 0
end
local refreshQueued = false
local priceRefreshPending = false
local activeSection = "profit"
local ShowSection -- defined in Build; runs when the shell changes section
local profPickers = {} -- the profession pickers of the sections (sync with the open profession)
local sectionTabs = {} -- section id -> tab instance (Profit is this file; Craft queue, Materials, Alts are their modules)

---@param key string
---@return string
local function T(key, ...)
	return Agio.Strings.T("prof", key, ...)
end

---@return table model Agio.Professions advisor model
local function Model()
	return Agio.MODULES and Agio.MODULES.AdvisorModel
end

---@param itemID number|nil
---@return number|string
local function ItemIcon(itemID)
	local id = tonumber(itemID)
	if id and id > 0 then
		if Agio.Client.Has("GetItemIconByID") then
			local ok, icon = Agio.SafeCall("prof.advisor", "icon", Agio.Client.GetItemIconByID, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		if type(_G.GetItemIcon) == "function" then
			local ok, icon = Agio.SafeCall("prof.advisor", "itemIcon", _G.GetItemIcon, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
	end
	return 134400
end

---@return string
local function ProfessionName()
	local api = _G.C_TradeSkillUI
	if api and type(api.GetBaseProfessionInfo) == "function" then
		local ok, info = Agio.SafeCall("prof.advisor", "baseInfo", api.GetBaseProfessionInfo)
		if ok and type(info) == "table" and type(info.professionName) == "string" then
			return info.professionName
		end
	end
	return ""
end

---@param row table
---@return string
local function ProfitText(row)
	if not row.complete then
		return "|cff888888—|r"
	end
	if row.profit > 0 then
		return "|cff0CD29D+|r" .. Agio.Money.FormatCompact(row.profit)
	end
	if row.profit < 0 then
		return "|cffFF4D4D-|r" .. Agio.Money.FormatCompact(-row.profit)
	end
	return Agio.Money.FormatCompact(0)
end


---@param row table
---@return string
local function MarketPctText(row)
	if type(row.mktPct) ~= "number" then
		return "|cff888888—|r"
	end
	if row.mktPct >= 110 then
		return "|cff0CD29D" .. tostring(row.mktPct) .. "%|r"
	end
	if row.mktPct <= 80 then
		return "|cffFF4D4D" .. tostring(row.mktPct) .. "%|r"
	end
	return tostring(row.mktPct) .. "%"
end

---@param text string|nil
---@return string
local function NormalizeQuery(text)
	return tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", ""):lower()
end

local SOURCE_KEY = { craft = "src_craft", vendor = "src_npc", ah = "src_ah" }
-- The i18n key of each movable column's header (Core/GridColumns.lua "prof").
local HEADER_LABEL_KEY = {}
for _, entry in ipairs(Agio.GridColumns and Agio.GridColumns.Catalog(GRID_ID) or {}) do
	HEADER_LABEL_KEY[entry.key] = entry.labelKey
end

---@param key string a column key of the grid
---@return string|nil tip the full name of the column and what it means (the header tooltip), nil for an unknown key
local function ColumnTip(key)
	for _, e in ipairs(Agio.GridColumns and Agio.GridColumns.Catalog(GRID_ID) or {}) do
		if e.key == key then
			return Agio.Kit.ColumnTipText(T(e.nameKey), e.helpKey and T(e.helpKey) or nil)
		end
	end
	return nil
end

-- "Solo vendibles" needs 2.5 sales a day: the prototype's volume rule (vol >= 100, shown per day as vol / 40;
-- design/prototype/windows/professions.js, the sell preset and the "POR DÍA" column).
local SELL_PER_DAY_MIN = 2.5

-- A recipe passes every preset that is on (AND, as the prototype's preset row): "rent" has a full price and a profit,
-- "craft" has a full price for every material, and "sell" sells at least SELL_PER_DAY_MIN a day (the engine's demand).
---@param r table a row of the model
---@return boolean
local function PassesPresets(r)
	if presets.rent and not (r.complete and r.profit > 0) then
		return false
	end
	if presets.craft and not r.complete then
		return false
	end
	return not presets.sell or (r.perDay ~= nil and r.perDay >= SELL_PER_DAY_MIN)
end

---@return boolean true when the search text or a preset narrows the list
local function FiltersActive()
	return searchQuery ~= "" or presets.rent or presets.craft or presets.sell
end

-- Fills `flat` with the visible recipe rows (and the lines of the expanded one), in the model's order (most profitable
-- first). The search is the shared item search (Agio.ItemMatch: ";" separates the searches; case and accents are ignored).
local function Flatten()
	flat = {}
	visibleRecipes = 0
	local parts = Agio.ItemMatch.Parse(searchQuery)
	for i = 1, #rows do
		local r = rows[i]
		if Agio.ItemMatch.Matches(r.name, parts) and PassesPresets(r) then
			visibleRecipes = visibleRecipes + 1
			flat[#flat + 1] = { kind = "row", row = r }
			if expanded == r.recipeID then
				for j = 1, #r.lines do
					flat[#flat + 1] = { kind = "line", line = r.lines[j] }
				end
			end
		end
	end
end

--- The section status: the calculation progress while the rows build, else the number of recipes shown (Ganancia) or
--- the number of recipes in the queue (the other sections).
local function UpdateStatus()
	if not frame then
		return
	end
	local text
	if activeSection == "profit" and buildDone < buildTotal then
		text = T("adv_loading", buildDone, buildTotal)
	elseif activeSection == "profit" then
		text = T("adv_count", visibleRecipes)
	else
		local count = 0
		if Agio.CraftQueue and type(Agio.CraftQueue.RecipeCount) == "function" then
			count = Agio.CraftQueue.RecipeCount()
		end
		text = T("queue_status_count", count)
	end
	frame:SetStatus(text)
	-- The Ganancia section repeats the count at the right end of its hint row (the prototype's row above the footer).
	if ui.hintCount then
		ui.hintCount:SetText(text)
	end
	-- The side navigation reads its counts when it lays out: the Ganancia count follows the rows built here.
	if frame.nav and type(frame.nav.Refresh) == "function" then
		frame.nav:Refresh()
	end
end

---@return number percent the Auction House cut (Auto: the open house, read live)
local function AdvisorCut()
	local model = Model()
	return model and model.PriceOptions().cutPct or Agio.Money.CurrentCutPct()
end

--- The secondary line of a craft row's tooltip: the net of the sale at the neutral house (Blackwater), so the player
--- sees the same sale at the house where the cut is 15 %. nil when the row has no auction sale price.
---@param row table|nil
---@return string|nil
function Advisor.TooltipNetLine(row)
	if type(row) ~= "table" or (tonumber(row.sale) or 0) <= 0 or row.saleChannel ~= "auction" then
		return nil
	end
	local pct = Agio.Money.CutPctFor("neutral")
	return T("adv_tip_net_neutral", pct, Agio.Money.FormatCompact(Agio.Money.NetAfterCut(row.sale, pct)))
end

local Render
local RenderAside

-- A pooled row of the advisor's list: a Button with the cells and the fields Render sets on it.
---@class AdvisorRow: Button
---@field _bg Texture
---@field _arrow Texture
---@field _icon Texture
---@field _name FontString
---@field _profit FontString
---@field _mkt FontString
---@field _sale FontString
---@field _cost FontString
---@field _perDay FontString
---@field _cells table<string, FontString>
---@field _view Frame the clipped view that holds the scrolling cells (from the pinned column's right edge)
---@field _kind string|nil
---@field _idx integer|nil
---@field _row table|nil
---@field _itemID number|nil

local FitCell = Agio.Theme.FitCell

--- A value cell: its text in the text colour, or a dash (no value) in the muted colour (the prototype's .m).
---@param fs FontString
---@param text string
local function ValueCell(fs, text)
	fs:SetText(text)
	local c = Agio.Theme.Token(text == "—" and "muted" or "text")
	Agio.Theme.SetTextColor(fs, c[1], c[2], c[3], c[4])
end

---@param i number
---@return AdvisorRow row
local function EnsureRow(i)
	local b = ui.pool[i]
	if b then
		return b
	end
	b = CreateFrame("Button", nil, ui.viewport) ---@cast b AdvisorRow
	b._bg = b:CreateTexture(nil, "BACKGROUND")
	b._bg:SetAllPoints()
	b._arrow = b:CreateTexture(nil, "ARTWORK")
	b._arrow:SetSize(9, 9)
	b._arrow:SetAlpha(0.6)
	b._arrow:SetPoint("LEFT", 6, 0)
	b._icon = b:CreateTexture(nil, "ARTWORK")
	b._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	b._name = Agio.Theme.CreateText(b, "cell")
	b._name:SetJustifyH(Agio.Kit.GetGridTextAlign())
	b._name:SetWordWrap(false)
	-- The scrolling cells sit in a view that starts at the pinned column's edge and clips them (LayoutColumns). The clip
	-- reaches the regions of its child frame, so the cells are drawn on that child, not on the view itself.
	b._view = CreateFrame("Frame", nil, b)
	b._view:SetClipsChildren(true)
	local strip = CreateFrame("Frame", nil, b._view)
	strip:SetAllPoints(b._view)
	b._profit = Agio.Theme.CreateText(strip, "cell")
	b._profit:SetJustifyH(Agio.Kit.GetGridTextAlign())
	b._mkt = Agio.Theme.CreateText(strip, "cell")
	b._mkt:SetJustifyH(Agio.Kit.GetGridTextAlign())
	b._sale = Agio.Theme.CreateText(strip, "cell")
	b._sale:SetJustifyH(Agio.Kit.GetGridTextAlign())
	b._cost = Agio.Theme.CreateText(strip, "cell")
	b._cost:SetJustifyH(Agio.Kit.GetGridTextAlign())
	b._perDay = Agio.Theme.CreateText(strip, "cell")
	b._perDay:SetJustifyH(Agio.Kit.GetGridTextAlign())
	b._cells = { cost = b._cost, sale = b._sale, profit = b._profit, mkt = b._mkt, perDay = b._perDay }
	b:SetScript("OnEnter", function(self)
		if self._kind == "row" then
			local acc = Agio.Theme.Token("acc")
			Agio.Theme.Color(self._bg, "fill", acc[1], acc[2], acc[3], 0.22)
		end
		local itemID = tonumber(self._itemID)
		local tip = _G.GameTooltip
		if itemID and itemID > 0 and tip then
			tip:SetOwner(self, "ANCHOR_RIGHT")
			if type(tip.SetItemByID) == "function" then
				if Agio.SafeCall then
					Agio.SafeCall("prof.advisor", "tooltip.setItemByID", tip.SetItemByID, tip, itemID)
				else
					tip:SetItemByID(itemID)
				end
			end
			local netLine = self._kind == "row" and Advisor.TooltipNetLine(self._row) or nil
			if netLine then
				tip:AddLine(netLine, 0.85, 0.85, 0.85, true)
			end
			tip:Show()
		end
	end)
	b:SetScript("OnLeave", function(self)
		Advisor.PaintRow(self)
		if _G.GameTooltip then
			_G.GameTooltip:Hide()
		end
	end)
	ui.pool[i] = b
	return b
end

---@param b table the row button
function Advisor.PaintRow(b)
	if b._kind == "row" then
		if b._row and b._row.recipeID == expanded then
			local acc = Agio.Theme.Token("acc")
			Agio.Theme.Color(b._bg, "fill", acc[1], acc[2], acc[3], 0.18)
		else
			Agio.Theme.Stripe(b._bg, b._idx % 2 == 0, 0.24, 0.10)
		end
	else
		Agio.Theme.Color(b._bg, "fill", 0.08, 0.08, 0.10, 0.45)
	end
end

-- Reads the shown movable columns of the grid from the saved configuration (the fixed recipe column is not in the list).
local function ReadColumns()
	shownMovable, shownSet = {}, {}
	local GC = Agio.GridColumns
	if not GC then return end
	local visible = GC.Visible(GRID_ID)
	for i = 1, #visible do
		local key = visible[i].key
		if key ~= FIXED_KEY then
			shownMovable[#shownMovable + 1] = key
			shownSet[key] = true
		end
	end
end

-- The width a numeric column needs: the widest text its values can show, measured with the cell font, or its header when that
-- is wider (the prototype's columns take what their text needs). Measured at every layout, so the text size and the
-- language decide it. The values are the worst ones of each format (the biggest sum of money, the 3-digit percentage).
local measureCell, measureHead = nil, nil
---@param key string
---@return number
local function MeasureColumn(key)
	if not measureCell then
		if not frame then return CELL_GAP end
		measureCell = Agio.Theme.CreateText(frame, "cell")
		measureHead = Agio.Theme.CreateText(frame, "colhead")
		-- Shown and transparent: a hidden string may not measure (the client's width is read from a shown one).
		measureCell:SetAlpha(0)
		measureHead:SetAlpha(0)
	end
	local sample
	if key == "mkt" then
		sample = "999%"
	elseif key == "perDay" then
		sample = "9999"
	else
		-- 999 gold 99 silver: the widest money text with its silver (above 999 gold the silver goes, and the text is shorter).
		sample = Agio.Money.FormatCompact(9999999)
		if key == "profit" then sample = "+" .. sample end
	end
	local cell, head = measureCell, measureHead
	if not (cell and head) then return CELL_GAP end
	cell:SetText(sample)
	head:SetText(T(HEADER_LABEL_KEY[key] or key))
	local w = math.max(Agio.Theme.MeasureText(cell, 0) or 0, Agio.Theme.MeasureText(head, 0) or 0)
	return math.ceil(w) + CELL_GAP
end

-- The scrolling columns of the grid, left to right: each one's slot is its width and the gap after it. The left edge of each
-- slot (gridColX) is measured from the start of the scrolling part; the pinned recipe column is in front of it.
---@return number[] slots
local function ScrollSlots()
	local slots = {}
	for i = 1, #shownMovable do
		local key = shownMovable[i]
		colW[key] = MeasureColumn(key)
		slots[i] = colW[key] + CELL_GAP
	end
	return slots
end

--- Lays the grid out for the width of the list: the recipe column is pinned on the left (RECIPE_MIN_W at least) and takes
--- what the other columns leave; when they do not fit, they scroll (GridHScroll) in a clipped view. Sets the layout fields
--- used by the rows and the header (gridFixedW, gridScrollW, gridColX), keeps hOffset inside its range and logs the layout.
---@return table plan the GridHScroll plan of the shown columns
local function ComputeGrid()
	ReadColumns()
	local availW = ui.viewport and ui.viewport:GetWidth() or 0
	local slots = ScrollSlots()
	local scrollW = 0
	local x = 0
	for i = 1, #shownMovable do
		gridColX[shownMovable[i]] = x
		x = x + slots[i]
		scrollW = scrollW + slots[i]
	end
	local plan = GridHScroll.Plan(RECIPE_MIN_W, slots, availW)
	GridHScroll.Report(GRID_ID, plan)
	hOffset = GridHScroll.ClampOffset(hOffset, plan.maxOffset)
	gridFixedW = plan.fixedW
	gridScrollW = scrollW
	return plan
end

-- Right edge of the recipe name: the pinned column's right edge, before the scrolling part.
---@param b table the row button
local function SetNameRight(b)
	b._name:SetPoint("RIGHT", b, "LEFT", gridFixedW - CELL_GAP, 0)
end

-- Places the cells of a row for the grid of ComputeGrid: the scrolling cells sit in the row's view (which starts at the
-- pinned column's edge) at their column's place minus the scroll offset; the view clips what scrolls out of it.
---@param b table the row button
local function LayoutColumns(b)
	-- Each column is justified by its own alignment (Core/GridColumns.lua); the recipe is the fixed column, on the left.
	local GC = Agio.GridColumns
	b._name:SetJustifyH(GC.Justify(GC.AlignOf(GRID_ID, "recipe")))
	for key, fs in pairs(b._cells) do
		fs:SetJustifyH(GC.Justify(GC.AlignOf(GRID_ID, key)))
	end
	b._view:ClearAllPoints()
	b._view:SetPoint("TOPLEFT", b, "TOPLEFT", gridFixedW, 0)
	b._view:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
	for _, key in ipairs(shownMovable) do
		local fs = b._cells[key]
		fs:ClearAllPoints()
		fs:SetPoint("LEFT", b._view, "LEFT", GridHScroll.CellX(gridFixedW + gridColX[key], gridFixedW, hOffset), 0)
		fs:SetWidth(colW[key])
	end
end

-- Shows the cells of the set `wanted` that the configuration shows, and hides the others.
---@param b table the row button
---@param wanted table<string, boolean>
local function ShowCells(b, wanted)
	for key, fs in pairs(b._cells) do
		if wanted[key] and shownSet[key] then
			fs:Show()
		else
			fs:Hide()
		end
	end
end

Render = function()
	if not frame then
		return
	end
	Flatten()
	Advisor.LayoutHeader()
	-- The list box less its top inset (1 px) and the bottom inset the bar takes (LayoutHeader sets it).
	local viewH = (ui.box:GetHeight() or 0) - 1 - gridBottom
	if viewH < ROW_H then
		viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 130
	end
	local visible = math.max(1, math.floor(viewH / ROW_H))
	local total = #flat
	local maxOff = math.max(0, total - visible)
	offset = math.max(0, math.min(offset, maxOff))
	if ui.scroll then
		ui.scroll:SetRange(total, visible)
		ui.scroll:SetOffset(offset, true)
	end
	local showEmpty = total == 0 and buildDone >= buildTotal
	ui.empty:SetShown(showEmpty)
	if showEmpty then
		if #rows > 0 and FiltersActive() then
			ui.empty:SetText(T("adv_no_matches"))
		else
			ui.empty:SetText(T("adv_empty"))
		end
	end

	local y = 0
	local used = 0
	for slot = 1, visible do
		local entry = flat[offset + slot]
		local b = ui.pool[slot] or EnsureRow(slot)
		if not entry then
			b:Hide()
		else
			local h = (entry.kind == "line") and LINE_H or ROW_H
			b:SetHeight(h)
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", ui.viewport, "TOPLEFT", 0, -y)
			b:SetPoint("TOPRIGHT", ui.viewport, "TOPRIGHT", 0, -y)
			y = y + h
			b._kind = entry.kind
			b._idx = offset + slot
			LayoutColumns(b)
			if entry.kind == "row" then
				local r = entry.row
				b._row = r
				b._itemID = tonumber(r.outputItemID)
				b._arrow:SetTexture(expanded == r.recipeID and Agio.Kit.Icons.minus or Agio.Kit.Icons.plus)
				b._arrow:Show()
				b._icon:SetSize(16, 16)
				b._icon:ClearAllPoints()
				b._icon:SetPoint("LEFT", 20, 0)
				b._icon:SetTexture(ItemIcon(r.outputItemID))
				b._icon:Show()
				b._name:ClearAllPoints()
				b._name:SetPoint("LEFT", b._icon, "RIGHT", 6, 0)
				SetNameRight(b)
				FitCell(b._name, r.name or "")
				ValueCell(b._cost, r.cost > 0 and Agio.Money.FormatCompact(r.cost) or "—")
				ValueCell(b._sale, r.sale > 0 and Agio.Money.FormatCompact(r.sale) or "—")
				ValueCell(b._profit, ProfitText(r))
				ValueCell(b._mkt, MarketPctText(r))
				ValueCell(b._perDay, r.perDay and string.format("%.0f", r.perDay) or "—")
				ShowCells(b, CELLS_ROW)
				b:SetScript("OnClick", function()
					selected = r.recipeID
					expanded = Model().ToggleExpanded(expanded, r.recipeID)
					Render()
				end)
			elseif entry.kind == "line" then
				local l = entry.line
				b._row = nil
				b._itemID = tonumber(l.itemID)
				b._arrow:Hide()
				b._icon:SetSize(14, 14)
				b._icon:ClearAllPoints()
				b._icon:SetPoint("LEFT", 28 + (l.depth or 0) * 14, 0)
				b._icon:SetTexture(ItemIcon(l.itemID))
				b._icon:Show()
				b._name:ClearAllPoints()
				b._name:SetPoint("LEFT", b._icon, "RIGHT", 6, 0)
				SetNameRight(b)
				FitCell(b._name, string.format("%s x%d", tostring(l.name or ""), l.qty or 1))
				ValueCell(b._cost, l.cost > 0 and Agio.Money.FormatCompact(l.cost) or "—")
				local saleKey = SOURCE_KEY[l.source] or "src_ah"
				Agio.Theme.Text.SetComposed(b._sale, function() return "|cffDCA77F" .. T(saleKey) .. "|r" end)
				b._profit:SetText("")
				b._mkt:SetText("")
				b._perDay:SetText("")
				ShowCells(b, CELLS_LINE)
				b:SetScript("OnClick", nil)
			else
				local r = entry.row
				b._row = nil
				b._itemID = nil
				b._arrow:Hide()
				b._icon:Hide()
				b._name:ClearAllPoints()
				b._name:SetPoint("LEFT", 28, 0)
				b._name:SetPoint("RIGHT", b, "RIGHT", -6, 0)
				if r.sale > 0 then
					local net = r.sale
					if r.saleChannel == "auction" and Agio.Money and Agio.Money.NetAfterCut then
						net = Agio.Money.NetAfterCut(r.sale, AdvisorCut())
					end
					FitCell(b._name, T("adv_total", Agio.Money.FormatCompact(r.cost), Agio.Money.FormatCompact(net), ProfitText(r)))
				else
					FitCell(b._name, T("adv_nosale"))
				end
				ShowCells(b, CELLS_NONE)
				b:SetScript("OnClick", nil)
			end
			Advisor.PaintRow(b)
			b:Show()
			used = used + 1
		end
	end
	for i = visible + 1, #ui.pool do
		ui.pool[i]:Hide()
	end

	RenderAside()
	UpdateStatus()
	if activeSection == "recipes" and sectionTabs.recipes and type(sectionTabs.recipes.Refresh) == "function" then
		sectionTabs.recipes:Refresh()
	end
end

--- Lays the header out for the grid of ComputeGrid: the recipe header is the pinned column; the headers of the shown columns
--- sit in a view from the pinned column's edge and scroll with the rows (the same offset). Hides the headers of the columns
--- the configuration hides, and sets the bar and the rows' bottom inset (the bar shows only while the columns scroll).
function Advisor.LayoutHeader()
	if not (ui.head and ui.colHdr and ui.colRecipe and ui.headView and ui.hbar and ui.box) then return end
	local plan = ComputeGrid()
	-- The header and the rows share one x-frame: the list starts GRID_LEFT px in and ends GRID_RIGHT px short of the head.
	ui.colRecipe:SetJustifyH(Agio.GridColumns.Justify(Agio.GridColumns.AlignOf(GRID_ID, "recipe")))
	ui.colRecipe:ClearAllPoints()
	ui.colRecipe:SetPoint("LEFT", ui.head, "LEFT", GRID_LEFT + ICON_X, 0)
	ui.colRecipe:SetPoint("RIGHT", ui.head, "LEFT", GRID_LEFT + gridFixedW - CELL_GAP, 0)
	ui.colRecipeHit:ClearAllPoints()
	ui.colRecipeHit:SetAllPoints(ui.colRecipe)

	ui.headView:ClearAllPoints()
	ui.headView:SetPoint("TOPLEFT", ui.head, "TOPLEFT", GRID_LEFT + gridFixedW, 0)
	ui.headView:SetPoint("BOTTOMRIGHT", ui.head, "BOTTOMRIGHT", -GRID_RIGHT, 0)
	-- The headers chain from the right, as the cells of a row are placed: the last column ends CELL_GAP short of the end of the
	-- scrolling part (less the scroll offset), and each column before it ends CELL_GAP short of the next one's left edge.
	local anchor, point, xoff = ui.headStrip, "LEFT", gridScrollW - CELL_GAP - hOffset
	for i = #shownMovable, 1, -1 do
		local key = shownMovable[i]
		local fs = ui.colHdr[key]
		fs:ClearAllPoints()
		fs:SetPoint("RIGHT", anchor, point, xoff, 0)
		fs:SetWidth(colW[key])
		fs:SetJustifyH(Agio.GridColumns.Justify(Agio.GridColumns.AlignOf(GRID_ID, key)))
		fs:Show()
		ui.colHit[key]:ClearAllPoints()
		ui.colHit[key]:SetAllPoints(fs)
		ui.colHit[key]:Show()
		anchor, point, xoff = fs, "LEFT", -CELL_GAP
	end
	for key, fs in pairs(ui.colHdr) do
		if not shownSet[key] then
			fs:Hide()
			ui.colHit[key]:Hide()
		end
	end

	ui.hbar:SetRange(gridScrollW, plan.viewW)
	ui.hbar:SetOffset(hOffset, true)
	ui.hbar:SetShown(not plan.fits)
	-- The rows stop above the bar while the columns scroll.
	gridBottom = plan.fits and 1 or (1 + GridHScroll.BAR_H + GRID_BAR_GAP)
	ui.viewport:SetPoint("BOTTOMRIGHT", ui.box, "BOTTOMRIGHT", -GRID_RIGHT, gridBottom)
end

--- The title of the window: "Profesiones · <profession>" while a profession is open, "Profesiones" otherwise.
---@return string
local function TitleText()
	local name = ProfessionName()
	if name ~= "" then
		return T("adv_title_prof", name)
	end
	return T("adv_title")
end

-- The filter buttons (the prototype's "Filtros", Theme.Choice.CreateFilterButton). Every view of this window holds its
-- filters in one button; the groups are built here, so the Ganancia, Fabricación, Sin conocer and Materiales tabs share
-- one set of options and one way to read and refresh them. The labels are read when they show, so a language change is
-- at once; the buttons are read again on every state or language change (RefreshFilterButtons).
local filterButtons = {}

--- Reads every tracked filter button again: its text, its badge and its width.
local function RefreshFilterButtons()
	for i = 1, #filterButtons do
		filterButtons[i]:Refresh()
	end
end

local Filters = {}
Advisor.Filters = Filters -- the filter groups and options the tabs build their Filtros buttons from (ctx.Filters)

--- Keeps a filter button of the window, so RefreshFilterButtons reads it again.
---@param btn table the button of Theme.Choice.CreateFilterButton
---@return table btn
function Filters.Track(btn)
	filterButtons[#filterButtons + 1] = btn
	return btn
end

---@param id any
---@param key string the i18n key of the option's label
---@return table option { id, label }
local function Option(id, key)
	return { id = id, label = function() return T(key) end }
end

-- The options of each filter (the ids are the values the window keeps; the labels are the existing i18n keys).
Filters.SCOPE = { Option("known", "adv_known"), Option("all", "adv_all") }
Filters.PRICE = { Option("market", "adv_price_market"), Option("min", "adv_price_min") }
Filters.PRESET = { Option("rent", "adv_preset_rent"), Option("craft", "adv_preset_craft"), Option("sell", "adv_preset_sell") }
Filters.SOURCE = { Option("AH", "src_ah"), Option("NPC", "src_npc"), Option("Craft", "src_craft") }
Filters.UNKNOWN_SOURCE = { Option("all", "unk_filter_all"), Option("ah", "unk_filter_ah"), Option("other", "unk_filter_other") }

--- The number of options that are chosen now.
---@param options table[]
---@param isOn fun(id: any): boolean
---@return integer
local function CountOn(options, isOn)
	local n = 0
	for _, opt in ipairs(options) do
		if isOn(opt.id) then
			n = n + 1
		end
	end
	return n
end

--- A group of one choice: its options, the chosen id (read and written through the two callbacks) and its default.
---@param labelKey string
---@param options table[]
---@param get fun(): any
---@param set fun(id: any)
---@param default any
---@return AgioThemeFilterGroup
function Filters.Single(labelKey, options, get, set, default)
	return {
		label = function() return T(labelKey) end,
		options = options,
		isOn = function(id) return get() == id end,
		choose = set,
		changed = function() return get() ~= default end,
		summary = function()
			for _, opt in ipairs(options) do
				if opt.id == get() then
					return opt.label()
				end
			end
			return ""
		end,
	}
end

--- A group of several choices (the menu stays open): none, all, one option's label or the number chosen, as the prototype's
--- summary. `defaultAll` says that the group starts with every option on (its badge counts the options turned off).
---@param labelKey string
---@param options table[]
---@param isOn fun(id: any): boolean
---@param toggle fun(id: any)
---@param defaultAll boolean
---@return AgioThemeFilterGroup
function Filters.Multi(labelKey, options, isOn, toggle, defaultAll)
	local noneKey = defaultAll and "adv_filter_none" or "adv_filter_off"
	return {
		label = function() return T(labelKey) end,
		options = options,
		multi = true,
		isOn = isOn,
		choose = toggle,
		changed = function()
			return CountOn(options, isOn) ~= (defaultAll and #options or 0)
		end,
		summary = function()
			local n = CountOn(options, isOn)
			if n == 0 then
				return T(noneKey)
			end
			if defaultAll and n == #options then
				return T("adv_filter_all")
			end
			if n == 1 then
				for _, opt in ipairs(options) do
					if isOn(opt.id) then
						return opt.label()
					end
				end
			end
			return T("adv_filter_count", n)
		end,
	}
end

-- The profession picker: the professions of the character that have recipes (Model.CraftProfessions). The open profession
-- is the one selected; when the list does not hold it, its name is shown as a disabled entry, so the window still says
-- which profession it lists.
---@return table[] items { { id, label, disabled } }
local function ProfessionItems()
	local model = Model()
	return model and model.CraftProfessions() or {}
end

-- The picker is as wide as its label and its chevron (14 px, 2 px before it, Theme.Choice.CreateMinimalPicker): the subtitle
-- starts at the picker's right edge, so a wider button would leave a gap before the "· ..." text.
local PICKER_CHEVRON_W = 16
---@param picker table the minimal picker
---@return number width
local function PickerWidth(picker)
	return math.ceil(picker._label:GetStringWidth() or 0) + PICKER_CHEVRON_W
end

local function ApplyProfessionPicker()
	local items = ProfessionItems()
	local name = ProfessionName()
	local current = nil
	for _, item in ipairs(items) do
		if item.label == name then
			current = item.id
		end
	end
	if current == nil and name ~= "" then
		table.insert(items, 1, { id = name, label = name, disabled = true })
		current = name
	end
	for i = 1, #profPickers do
		local picker = profPickers[i]
		picker._items = items
		picker:SetValue(current)
		picker:SetWidth(PickerWidth(picker))
	end
end

--- The picker chose a profession: the client opens it, and its recipe list reaches the window through the trade skill
--- events. A refusal (no profession API, or the call fails) is said in a toast and the picker shows the open profession.
---@param id number|string the picked skill line (a disabled entry is the open profession's name)
local function OnProfessionPicked(id)
	local model = Model()
	if not model or type(id) ~= "number" or not model.OpenProfession(id) then
		Agio.Log("warn", "prof.advisor", "profession.switch.refused", "Profession switch refused: the client did not open it", {
			skillLine = id,
		})
		Agio.Kit.Notify(T("adv_prof_switch_unavailable"), "warn")
		ApplyProfessionPicker()
		return
	end
	Agio.Log("info", "prof.advisor", "profession.switch", "Profession switch requested", { skillLine = id })
end

-- The Auction House is open: the reagent search of the side panel needs it (Agio.AH.Gate, as the overlay).
---@return boolean
local function AHIsOpen()
	local gate = Agio.AH and Agio.AH.Gate
	return gate ~= nil and type(gate.IsAHOpen) == "function" and gate.IsAHOpen() == true
end

---@param recipeID number|nil
---@return table|nil row the model's row of the recipe, nil when the list does not hold it
local function FindRow(recipeID)
	if recipeID == nil then
		return nil
	end
	local listed = nil
	for i = 1, #rows do
		if rows[i].recipeID == recipeID then
			listed = rows[i]
			break
		end
	end
	if listed then
		-- A live price may have rebuilt the row in the cache (the queue's rows, while the list is closed): the newer copy wins.
		local model = Model()
		local cached = model and type(model.GetCachedRow) == "function" and model.GetCachedRow(recipeID) or nil
		return cached or listed
	end
	return nil
end

---@param r table a row of the model
---@return number count the distinct materials the Auction House sells, at every depth (a craft is not one)
local function AHMaterialCount(r)
	local seen, count = {}, 0
	for _, line in ipairs(r.lines or {}) do
		if line.source == "ah" then
			local key = tostring(line.itemID or line.name)
			if not seen[key] then
				seen[key] = true
				count = count + 1
			end
		end
	end
	return count
end

--- Sends the recipe's materials to the Auction House reagent search (PROFESSION_REAGENTS_SEARCH, the same event the
--- overlay uses). With the house closed it is refused with a toast.
---@param r table|nil a row of the model
---@return boolean sent
local function SearchMaterials(r)
	if not r then
		return false
	end
	local count = AHMaterialCount(r)
	if not AHIsOpen() then
		Agio.Log("warn", "prof.advisor", "reagents.refused", "Materials search refused: the Auction House is closed", {
			recipeID = r.recipeID,
			materials = count,
		})
		Agio.Kit.Notify(T("adv_search_ah_closed"), "warn")
		return false
	end
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	local model = Model()
	local eval = nil
	if CP and type(CP.EvaluateRecipe) == "function" and model then
		eval = CP.EvaluateRecipe(r.recipeID, nil, model.PriceOptions())
	end
	if not eval or type(eval.reagents) ~= "table" or #eval.reagents == 0 or not (Agio.Events and Agio.Events.Emit) then
		Agio.Log("info", "prof.advisor", "reagents.none", "Materials search has nothing to search", { recipeID = r.recipeID })
		return false
	end
	Agio.Log("info", "prof.advisor", "reagents.search", "Materials search sent to the Auction House", {
		recipeID = r.recipeID,
		reagents = #eval.reagents,
		materials = count,
	})
	Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", { recipeID = r.recipeID, name = eval.name, reagents = eval.reagents })
	Agio.Kit.Notify(T("adv_search_started", count), "info")
	return true
end

--- Re-applies the translated labels, the header and the empty text of the window.
local function ApplyLabels()
	if not frame then
		return
	end
	Agio.Theme.Text.SetComposed(frame.titleText, TitleText)
	if Advisor.UpdateHeader then
		Advisor.UpdateHeader()
	end
	ApplyProfessionPicker()
	if ui.footLeft then
		ui.footLeft:SetText(T("adv_hint"))
	end
	if ui.colRecipe then
		ui.colRecipe:SetText(T("adv_col_recipe"))
	end
	for key, fs in pairs(ui.colHdr or {}) do
		fs:SetText(T(HEADER_LABEL_KEY[key] or key))
	end
	if ui.reload then
		ui.reload._tooltip = T("adv_reload")
	end
	RefreshFilterButtons()
	if ui.searchBox then
		local placeholder = Agio.Strings.T("theme", "search_placeholder")
		ui.searchBox._twPlaceholder = placeholder
		if type(ui.searchBox.Instructions) == "table" and ui.searchBox.Instructions.SetText then
			ui.searchBox.Instructions:SetText(placeholder)
		end
	end
	if ui.empty then
		if #rows > 0 and FiltersActive() then
			ui.empty:SetText(T("adv_no_matches"))
		else
			ui.empty:SetText(T("adv_empty"))
		end
	end
	if frame and frame.nav and type(frame.nav.Refresh) == "function" then
		frame.nav:Refresh()
	end
end

-- Computes the recipe rows in small batches across frames so opening a big profession never freezes the game.
-- The first build shows the rows as they arrive; a later refresh (prices moved, the recipe list updated) builds the
-- new list on the side and swaps it in one go, keeping the scroll position and the expanded recipe, so the list
-- never blanks or jumps.
local lastSignature = nil
local lastBuiltAt = 0
-- The AH cut the rows were built with: the rows bake it in, so a change (the Auction House opened or closed) rebuilds them.
local lastCutPct = nil

---@param ids table
---@return string
local function Signature(ids)
	return tostring(#ids) .. ":" .. tostring(ids[1] or 0) .. ":" .. tostring(ids[#ids] or 0) .. ":" .. tostring(showAll) .. ":" .. tostring(priceMode)
end

--- The price options of the rows: the Professions configuration page and the price mode of this window.
---@param model table AdvisorModel
---@return table
local function RowOptions(model)
	local opts = model.PriceOptions()
	opts.priceMode = priceMode
	return opts
end

-- The queue's recipes that the list does not show keep a cached row too (the Craft queue and the Materials read it): they
-- are rebuilt with the list, so they follow the prices while the window is open.
---@param model table AdvisorModel
---@param ids number[] the recipes of the list
---@param rowOpts table
local function RebuildQueueOutside(model, ids, rowOpts)
	local CQ = Agio.CraftQueue
	if not CQ or type(CQ.GetQueue) ~= "function" then
		return
	end
	local listed = {}
	for i = 1, #ids do
		listed[ids[i]] = true
	end
	local queue = CQ.GetQueue()
	for i = 1, #queue do
		local id = tonumber(queue[i] and queue[i].recipeID)
		if id and not listed[id] then
			model.BuildRow(id, rowOpts)
		end
	end
end

-- Adds the rows of `ids` to `target` in batches across frames; `token` is the refresh this run belongs to.
---@param token number
---@param model table AdvisorModel
---@param ids number[]
---@param target table[]
---@param firstBuild boolean
---@param signature string
---@param t0 number client time the refresh started
local function BuildRows(token, model, ids, target, firstBuild, signature, t0)
	local idx = 0
	local rowOpts = RowOptions(model)
	local function Step()
		if token ~= buildToken or not frame or not frame:IsShown() then
			return
		end
		local stop = math.min(idx + BATCH, #ids)
		while idx < stop do
			idx = idx + 1
			local row = model.BuildRow(ids[idx], rowOpts)
			if row then
				target[#target + 1] = row
			end
		end
		buildDone = idx
		if firstBuild then
			model.SortRows(target)
			Render()
		elseif idx >= #ids then
			model.SortRows(target)
			rows = target
			Render()
		end
		if idx < #ids then
			if _G.C_Timer and _G.C_Timer.After then
				_G.C_Timer.After(0, function()
					Agio.SafeCall("prof.advisor", "refresh.step", Step)
				end)
			end
		else
			buildOpen = false
			RebuildQueueOutside(model, ids, rowOpts)
			lastSignature = signature
			lastCutPct = rowOpts.cutPct
			lastBuiltAt = (_G.GetTime and _G.GetTime()) or 0
			if not firstBuild then
				buildDone, buildTotal = #ids, #ids
				Render()
			end
			Agio.Log("info", "prof.advisor", "refresh.done", "Advisor rows built", {
				recipes = #rows,
				showAll = showAll,
				firstBuild = firstBuild,
			}, ((((_G.GetTime and _G.GetTime()) or 0) - t0) * 1000))
		end
	end
	Agio.SafeCall("prof.advisor", "refresh.first", Step)
end

--- Rebuilds the rows from the model. The output index (sub-recipes) is built first, in chunks: the window shows at once,
--- and the rows fill in when the index is ready (CraftProfit.RequestOutputIndex).
function Advisor.Refresh()
	local model = Model()
	local CP = Agio.MODULES and Agio.MODULES.CraftProfit
	if not frame or not model or not CP then
		return
	end
	-- Another profession (the picker, or the player's own): its recipes are another selection (prototype "changed:prof").
	local profession = ProfessionName()
	if lastProfession ~= nil and profession ~= lastProfession then
		selected = nil
		expanded = nil
		offset = 0
	end
	lastProfession = profession
	ApplyLabels()
	-- The Unknown list depends on the profession and on the learned recipes: it reads them again (the last complete list is
	-- kept while they are unchanged, see AdvisorModel.StartUnknownBuild).
	if activeSection == "unknown" and sectionTabs.unknown and type(sectionTabs.unknown.Refresh) == "function" then
		sectionTabs.unknown.Refresh()
	end
	buildToken = buildToken + 1
	local token = buildToken
	local ids = model.RecipeIDs(showAll)
	local signature = Signature(ids)
	local firstBuild = (#rows == 0) or (signature ~= lastSignature)
	local target = {}
	if firstBuild then
		rows = target
		offset = 0
		expanded = nil
	end
	buildDone, buildTotal = 0, #ids
	-- A full rebuild reads every price again: the recipes waiting for a live price are not needed.
	buildOpen = true
	ClearReprice()
	Render()
	local t0 = (_G.GetTime and _G.GetTime()) or 0
	if CP.RequestOutputIndex("advisor", function()
		if token == buildToken then
			BuildRows(token, model, ids, target, firstBuild, signature, t0)
		end
	end) then
		BuildRows(token, model, ids, target, firstBuild, signature, t0)
	end
end

---@param force boolean|nil
local function QueueRefresh(force)
	if refreshQueued then
		return
	end
	if not force then
		local model = Model()
		local now = (_G.GetTime and _G.GetTime()) or 0
		-- TRADE_SKILL_LIST_UPDATE fires often (every craft, every filter): refresh only when the recipe list
		-- changed or the last build is old enough for the prices to have moved.
		if model and lastSignature and Signature(model.RecipeIDs(showAll)) == lastSignature and (now - lastBuiltAt) < 20
			and model.PriceOptions().cutPct == lastCutPct then
			return
		end
	end
	refreshQueued = true
	local function Run()
		refreshQueued = false
		if frame and frame:IsShown() then
			Advisor.Refresh()
		end
	end
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(0.6, Run)
	else
		Run()
	end
end

-- Dock: right of the Blizzard profession window and its profession icon strip, unless the player moved the window (a saved
-- position is kept). The window keeps its own size: it opens at the shell's default size.
---@param f Frame the advisor window
local function Dock(f)
	local saved = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout(LAYOUT_KEY)
	if type(saved) == "table" and saved.point then
		return
	end
	local pf = _G.ProfessionsFrame
	f:ClearAllPoints()
	if pf and pf.GetRight then
		f:SetPoint("TOPLEFT", pf, "TOPRIGHT", DOCK_OFFSET_X, 0)
	else
		f:SetPoint("CENTER", _G.UIParent, "CENTER", 360, 0)
	end
end


-- The side panel of Ganancia (the prototype's aside, design/prototype/windows/professions.js profitAside): the selected
-- recipe's profit card with its net sale, its cost, sale, %MKT and sales per day, its top-level materials, the search of
-- its materials in the Auction House, and the calculation settings. Without a selection it shows the hint, and the
-- settings. The shell's aside is 280 wide with 16 px of padding; the content scrolls when the window is short.
local ASIDE_W = 248
local ASIDE_LINE_H = 18
local SOURCE_TOKEN = { craft = "good", vendor = "warn", ah = "acc" }

---@param v number a profit, copper
---@return string signed "+1g 2s 3c", "-…" for a loss, the zero amount for none
local function SignedMoney(v)
	if v > 0 then
		return "+" .. Agio.Money.FormatCompact(v)
	end
	if v < 0 then
		return "-" .. Agio.Money.FormatCompact(-v)
	end
	return Agio.Money.FormatCompact(0)
end

--- The source tag of a material line: its name in the source's colour (the palette token), as the prototype's srcTag.
---@param source string
---@return string
local function SourceTag(source)
	local label = T(SOURCE_KEY[source] or "src_ah")
	local c = Agio.Theme.Token(SOURCE_TOKEN[source] or "acc")
	if type(c) ~= "table" or type(c.r) ~= "number" then
		return label
	end
	return string.format("|cff%02x%02x%02x%s|r", c.r * 255, c.g * 255, c.b * 255, label)
end

-- An empty state (the prototype's .empty): its icon (28 px, muted) over its text, both centred in the box.
local EMPTY_ICON, EMPTY_GAP, EMPTY_LINE_H, EMPTY_PAD_X = 28, 8, 16.8, 20

--- Lays the icon and the text of an empty state out, centred in its box; the text is `width` wide.
local function LayoutEmpty(box, width)
	box.text:SetWidth(math.max(40, width))
	local textH = box.text:GetStringHeight()
	if type(textH) ~= "number" or textH < 1 then
		textH = EMPTY_LINE_H
	end
	local total = EMPTY_ICON + EMPTY_GAP + textH
	box.neededH = total -- the height the icon and the text need: the aside grows the box to it (a long text in another language)
	box.icon:ClearAllPoints()
	box.icon:SetPoint("TOP", box, "CENTER", 0, total / 2)
	box.text:ClearAllPoints()
	box.text:SetPoint("TOP", box.icon, "BOTTOM", 0, -EMPTY_GAP)
end

---@class AgioAdvisorEmptyState: Frame
---@field icon Texture
---@field text FontString
---@field SetMessage fun(self: AgioAdvisorEmptyState, text: string)
--- An empty state with the icon `iconName` (a Theme.Icons name). SetMessage sets its text and centres it again; the box
--- must have its size before the first SetMessage.
---@param parent Frame
---@param iconName string
---@return AgioAdvisorEmptyState box
local function NewEmptyState(parent, iconName)
	local Theme = Agio.Theme
	local box = _G.CreateFrame("Frame", nil, parent)
	---@cast box AgioAdvisorEmptyState
	box.icon = box:CreateTexture(nil, "ARTWORK")
	box.icon:SetSize(EMPTY_ICON, EMPTY_ICON)
	if Theme.Icons then
		Theme.Icons.Bind(box.icon, iconName, "muted")
	end
	box.text = Theme.CreateText(box, "body", "muted")
	box.text:SetJustifyH("CENTER")
	box.text:SetWordWrap(true)
	function box.SetMessage(self, text)
		self.text:SetText(text)
		LayoutEmpty(self, self:GetWidth() - 2 * EMPTY_PAD_X)
	end
	return box
end

-- The least height of the advisor's empty state (its icon and two lines of text); the settings start under the box (a gap of 8 px).
local ADVISOR_EMPTY_H = 56

--- Builds the aside's widgets once (the shell calls this at build). They are placed by RenderAside.
---@param body Frame the shell's aside body
local function BuildAside(body)
	local Theme = Agio.Theme
	local container, _, child = Agio.Kit.CreateSlimScrollFrame(body, { barWidth = 4, wheelStep = ASIDE_LINE_H })
	if container then
		container:SetAllPoints(body)
	end
	local content = child or body
	local a = { container = container, content = content, lines = {}, kv = {}, set = {} }
	ui.aside = a
	a.empty = NewEmptyState(content, "book")
	a.kpi = Theme.Panels.CreateKPI(content, T("adv_kpi_gain"), "—")
	a.kpi:SetWidth(ASIDE_W)
	a.sub = Theme.CreateText(content, "dim", 11)
	a.sub:SetWidth(ASIDE_W)
	a.sub:SetJustifyH("LEFT")
	for i = 1, 4 do
		local l = Theme.CreateText(content, "dim", 11)
		l:SetJustifyH("LEFT")
		local v = Theme.CreateText(content, "text", 11)
		v:SetJustifyH("RIGHT")
		a.kv[i] = { l = l, v = v }
	end
	a.matsLabel = Theme.CreateText(content, "section", 9)
	a.searchBtn = Theme.Button.Create(content, { text = T("adv_search_mats"), width = ASIDE_W, height = 22, onClick = function()
		SearchMaterials(FindRow(selected))
	end })
	a.searchCount = Theme.CreateText(content, "dim", 11)
	a.set.label = Theme.CreateText(content, "section", 9)
	a.set.feeL = Theme.CreateText(content, "dim", 11)
	a.set.feeV = Theme.CreateText(content, "text", 11)
	a.set.feeV:SetJustifyH("RIGHT")
	a.set.feeNote = Theme.CreateText(content, "dim", 10)
	a.set.ageL = Theme.CreateText(content, "dim", 11)
	a.set.ageV = Theme.CreateText(content, "text", 11)
	a.set.ageV:SetJustifyH("RIGHT")
	a.set.ageNote = Theme.CreateText(content, "dim", 10)
	for _, note in ipairs({ a.set.feeNote, a.set.ageNote }) do
		note:SetWidth(ASIDE_W)
		note:SetJustifyH("LEFT")
		note:SetWordWrap(true)
	end
	a.set.feeL:SetJustifyH("LEFT")
	a.set.ageL:SetJustifyH("LEFT")
	return a
end

---@param a table the aside
---@param i number the material line (1-based)
---@return table line { name, cost } FontStrings, created on first use
local function AsideLine(a, i)
	local line = a.lines[i]
	if not line then
		line = { name = Agio.Theme.CreateText(a.content, "text", 11), cost = Agio.Theme.CreateText(a.content, "dim", 11) }
		line.name:SetJustifyH("LEFT")
		line.name:SetWordWrap(false)
		line.cost:SetJustifyH("RIGHT")
		a.lines[i] = line
	end
	return line
end

-- Anchors a text at the aside's left (or right) edge, y points below its top.
local function PlaceLeft(a, widget, y)
	widget:ClearAllPoints()
	widget:SetPoint("TOPLEFT", a.content, "TOPLEFT", 0, -y)
end
local function PlaceRight(a, widget, y)
	widget:ClearAllPoints()
	widget:SetPoint("TOPRIGHT", a.content, "TOPRIGHT", 0, -y)
end

-- The gaps of the settings block: under its heading, between a label and its value, and after each row or note.
local SET_HEAD_GAP, SET_GAP, SET_ROW_GAP = 8, 8, 6

--- One setting row: the value sits at the aside's right edge and the label wraps in the width the value leaves, so the two
--- never overlap. Returns the y below the row (the row is as tall as its taller text).
---@param a table the aside
---@param label FontString
---@param value FontString
---@param y number
---@param w number the aside's content width
---@return number
local function LaySettingRow(a, label, value, y, w)
	-- The value keeps the same 4 px off the right edge as the width (AsideWidth), so its last glyph stays inside.
	value:ClearAllPoints()
	value:SetPoint("TOPRIGHT", a.content, "TOPRIGHT", -4, -y)
	label:SetWordWrap(true)
	label:SetWidth(math.max(40, w - math.ceil(value:GetStringWidth() or 0) - SET_GAP))
	PlaceLeft(a, label, y)
	local h = math.max(label:GetStringHeight() or 0, value:GetStringHeight() or 0)
	return y + h + SET_ROW_GAP
end

--- A note under a setting: its text wraps in the aside's width. Returns the y below it.
---@param a table the aside
---@param note FontString
---@param text string
---@param y number
---@param w number the aside's content width
---@return number
local function LaySettingNote(a, note, text, y, w)
	note:SetText(text)
	note:SetWidth(w)
	PlaceLeft(a, note, y)
	return y + (note:GetStringHeight() or 0) + SET_ROW_GAP
end

-- The calculation settings, read from the Professions configuration page (shown here, changed there). Each row and note is
-- placed below the real height of the one above it, so a label that wraps pushes the rest down. Returns the y below.
---@param a table the aside
---@param y number
---@param w number the aside's content width
---@return number
local function LaySettings(a, y, w)
	local model = Model()
	local manual = model and model.ManualCutPct() or 0
	local days = model and model.PriceOptions().maxAgeDays or 0
	a.set.label:SetText(T("adv_settings"))
	PlaceLeft(a, a.set.label, y)
	y = y + (a.set.label:GetStringHeight() or 0) + SET_HEAD_GAP
	a.set.feeL:SetText(T("adv_set_fee"))
	local feeText = manual > 0 and ("" .. manual .. "%") or T("adv_set_fee_auto")
	a.set.feeV:SetText(feeText)
	y = LaySettingRow(a, a.set.feeL, a.set.feeV, y, w)
	y = LaySettingNote(a, a.set.feeNote, T("adv_set_fee_note"), y, w)
	a.set.ageL:SetText(T("adv_set_age"))
	a.set.ageV:SetText(T("adv_set_age_value", days))
	y = LaySettingRow(a, a.set.ageL, a.set.ageV, y, w)
	y = LaySettingNote(a, a.set.ageNote, T("adv_set_age_note"), y, w)
	return y
end

-- Hides the recipe part of the aside (every widget except the settings and the hint).
local function HideRecipePart(a)
	a.kpi:Hide()
	a.sub:Hide()
	for i = 1, #a.kv do
		a.kv[i].l:Hide()
		a.kv[i].v:Hide()
	end
	a.matsLabel:Hide()
	a.searchBtn:Hide()
	a.searchCount:Hide()
	for i = 1, #a.lines do
		a.lines[i].name:Hide()
		a.lines[i].cost:Hide()
	end
end

--- The width of the aside's content: the scroll child, which is the body less the bar, so narrower than ASIDE_W on the
--- shell's 280 px aside. It never exceeds ASIDE_W, and four pixels stay free at the right, so a value's last glyph never
--- touches the edge. Before the first layout (no measured width) it is ASIDE_W.
---@param a table the aside
---@return number
local function AsideWidth(a)
	local w = a.content and a.content:GetWidth() or 0
	if type(w) ~= "number" or w <= 0 then
		return ASIDE_W
	end
	return math.max(40, math.min(ASIDE_W, math.floor(w) - 4))
end

RenderAside = function()
	local a = ui.aside
	if not a or not frame then
		return
	end
	local w = AsideWidth(a)
	a.kpi:SetWidth(w)
	a.sub:SetWidth(w)
	a.searchBtn:SetWidth(w)
	local r = FindRow(selected)
	local total
	if not r then
		HideRecipePart(a)
		PlaceLeft(a, a.empty, 0)
		-- The box keeps ADVISOR_EMPTY_H, or grows to the height the text needs (a longer text wraps to more lines), and the
		-- settings start under it, so the text never draws over them.
		a.empty:SetSize(w, ADVISOR_EMPTY_H)
		a.empty:SetMessage(T("adv_hint"))
		local emptyH = math.max(ADVISOR_EMPTY_H, math.ceil(a.empty.neededH or 0))
		a.empty:SetSize(w, emptyH)
		a.empty:SetMessage(T("adv_hint"))
		a.empty:Show()
		total = LaySettings(a, emptyH + 8, w)
	else
		a.empty:Hide()
		a.kpi.value:SetText(r.complete and SignedMoney(r.profit) or "—")
		PlaceLeft(a, a.kpi, 0)
		a.kpi:Show()
		a.sub:SetText(r.complete and T("adv_net_sale", Agio.Money.FormatCompact(r.profit + r.cost)) or T("adv_price_missing"))
		PlaceLeft(a, a.sub, 82)
		a.sub:Show()
		local kvRows = {
			{ T("adv_row_cost"), r.cost > 0 and Agio.Money.FormatCompact(r.cost) or "—" },
			{ T("adv_row_sale"), r.sale > 0 and Agio.Money.FormatCompact(r.sale) or "—" },
			{ T("adv_row_pct"), r.mktPct and (tostring(r.mktPct) .. "%") or "—" },
			{ T("adv_row_day"), r.perDay and string.format("%.0f", r.perDay) or "—" },
		}
		for i = 1, #a.kv do
			local y = 108 + (i - 1) * ASIDE_LINE_H
			a.kv[i].l:SetText(kvRows[i][1])
			a.kv[i].v:SetText(kvRows[i][2])
			PlaceLeft(a, a.kv[i].l, y)
			PlaceRight(a, a.kv[i].v, y)
			a.kv[i].l:Show()
			a.kv[i].v:Show()
		end
		local yMats = 108 + #a.kv * ASIDE_LINE_H + 12
		a.matsLabel:SetText(T("adv_materials"))
		PlaceLeft(a, a.matsLabel, yMats)
		a.matsLabel:Show()
		-- The top-level materials; the sub-recipes show in the list's expanded row.
		local yLine = yMats + 20
		local n = 0
		for _, line in ipairs(r.lines) do
			if (line.depth or 0) == 0 then
				n = n + 1
				local widgets = AsideLine(a, n)
				-- The source tag is a translated text: the line is composed, so a change of language writes it again.
				local name, qty, source = tostring(line.name or ""), line.qty or 1, line.source
				Agio.Theme.Text.SetComposed(widgets.name, function()
					return string.format("%s ×%d  %s", name, qty, SourceTag(source))
				end)
				widgets.cost:SetText(r.complete and (line.cost or 0) > 0 and Agio.Money.FormatCompact(line.cost) or "—")
				PlaceLeft(a, widgets.name, yLine + (n - 1) * ASIDE_LINE_H)
				PlaceRight(a, widgets.cost, yLine + (n - 1) * ASIDE_LINE_H)
				widgets.name:Show()
				widgets.cost:Show()
			end
		end
		for i = n + 1, #a.lines do
			a.lines[i].name:Hide()
			a.lines[i].cost:Hide()
		end
		local yBtn = yLine + n * ASIDE_LINE_H + 8
		PlaceLeft(a, a.searchBtn, yBtn)
		a.searchBtn:Show()
		a.searchCount:SetText(T("adv_search_mats_count", AHMaterialCount(r)))
		PlaceLeft(a, a.searchCount, yBtn + 28)
		a.searchCount:Show()
		total = LaySettings(a, yBtn + 56, w)
	end
	a.content:SetHeight(total)
	if a.container and type(a.container.UpdateScroll) == "function" then
		a.container:UpdateScroll(total)
	end
end

---@return table|nil frame
-- The gear in the title bar (prototype professions.js titleExtra "gear"): the house cut and the data age. The rows and
-- values are the ones the Configuration page writes (HubSettings), so the side panel follows them at once.
local function SettingRow(key)
	local HS = Agio.UI and Agio.UI.HubSettings
	for _, section in ipairs(HS and HS.SECTIONS or {}) do
		for _, row in ipairs(section.rows or {}) do
			if row.key == key then
				return row
			end
		end
	end
	return nil
end

-- The menu rows of one setting: a header with its name, then one row per value with the current value marked.
local function SettingMenuItems(items, headerKey, key)
	local HS = Agio.UI.HubSettings
	local row = SettingRow(key)
	if not row then
		return
	end
	items[#items + 1] = { header = T(headerKey) }
	local current = tostring(HS.Get(row))
	for _, value in ipairs(row.values) do
		items[#items + 1] = {
			label = HS.Label(row, value),
			active = tostring(value) == current,
			onClick = function()
				HS.Set(row, value)
			end,
		}
	end
end

local function ShowGear(anchor)
	local items = {}
	SettingMenuItems(items, "adv_set_fee", "profHubAHFeePct")
	items[#items + 1] = "-"
	SettingMenuItems(items, "adv_set_age", "profHubMinDataAgeDays")
	Agio.Theme.Menu.Show(anchor, items)
end

local function BuildTitleExtra(extra)
	local gear = Agio.Kit.CreateIgnoreButton(extra, 22, T("adv_gear_tip"), function(self)
		ShowGear(self)
	end, { iconName = "gear", iconSize = 16, restAlpha = 0.7 })
	gear:SetPoint("RIGHT", extra, "RIGHT", 0, 0)
	ui.gear = gear
	extra:SetWidth(22)
end

---@param parent Frame
---@return Frame picker
local function CreateProfessionPicker(parent)
	local picker = Agio.Theme.Choice.CreateMinimalPicker(parent, {}, nil, OnProfessionPicked, { tooltip = T("adv_prof_tip") })
	profPickers[#profPickers + 1] = picker
	return picker
end

--- The title of a section (the shell header title).
---@param id string
---@return string
local function SectionTitle(id)
	if id == "recipes" then
		return T("tab_recipes")
	elseif id == "materials" then
		return T("tab_materials")
	elseif id == "alts" then
		return T("tab_alts")
	elseif id == "unknown" then
		return T("tab_unknown")
	end
	return T("tab_craft")
end

--- The subtitle of a section: the profession picker's line (Profit, Craft queue and Unknown start it with the picker, as the
--- prototype), the material count (Materials) or the characters with a profession (Alts). Profit has no text of its own.
---@param id string
---@return string
local function SectionSubtitle(id)
	local tab = sectionTabs[id]
	if tab and type(tab.Subtitle) == "function" then
		local ok, text = Agio.SafeCall("prof.advisor", "section.subtitle", tab.Subtitle)
		if ok and type(text) == "string" then
			return text
		end
	end
	return ""
end

local function UpdateHeader()
	if not frame then
		return
	end
	frame:SetHeader(function()
		return SectionTitle(activeSection)
	end, function()
		return SectionSubtitle(activeSection)
	end)
end
Advisor.UpdateHeader = UpdateHeader

--- The price options the rows are built with (for the other windows that rebuild them).
---@return table|nil
function Advisor.GetRowOptions()
	local model = Model()
	return model and RowOptions(model) or nil
end

-- Runs one batch of the live-price rebuild (BATCH recipes), then the next one on the next frame; the last batch redraws
-- the list once. The list keeps its scroll position, its selection and its expanded recipe (they are not indexes).
local RepriceStep

local function ScheduleReprice()
	if repriceScheduled then
		return
	end
	repriceScheduled = true
	local timer = _G.C_Timer
	if timer and type(timer.After) == "function" then
		timer.After(0, function()
			Agio.SafeCall("prof.advisor", "reprice.step", RepriceStep)
		end)
	else
		RepriceStep()
	end
end

RepriceStep = function()
	repriceScheduled = false
	local model = Model()
	if not model or not frame or not frame:IsShown() or #repriceIDs == 0 then
		ClearReprice()
		return
	end
	local rowOpts = RowOptions(model)
	local batch = math.min(BATCH, #repriceIDs)
	for _ = 1, batch do
		local id = table.remove(repriceIDs, 1)
		repriceSet[id] = nil
		local fresh = model.BuildRow(id, rowOpts)
		if fresh then
			for i = 1, #rows do
				if rows[i].recipeID == id then
					rows[i] = fresh
					repriceReplaced = true
					break
				end
			end
		end
	end
	repriceCount = repriceCount + batch
	if #repriceIDs > 0 then
		ScheduleReprice()
		return
	end
	if repriceReplaced then
		model.SortRows(rows)
		repriceReplaced = false
	end
	Agio.Log("debug", "prof.advisor", "reprice.done", "Advisor rows rebuilt for live prices", { recipes = repriceCount })
	repriceCount = 0
	Render()
	if activeSection == "materials" then
		local tab = sectionTabs.materials
		if tab and type(tab.Refresh) == "function" then
			tab:Refresh()
		end
	end
	UpdateHeader()
end

--- The live prices moved (Agio.PriceFeed, while the window is open). A full scan (keys nil) is one full refresh. Otherwise
--- the Unknown tab reprices its rows at once, and the list and the queue's cached rows that read a moved item are rebuilt
--- in batches (or by a full refresh while a build is still running).
---@param keys string[]|nil the items whose price moved; nil when any item may have moved
local function OnPricesChanged(keys)
	local model = Model()
	if not model or not frame then
		return
	end
	local unknownTab = activeSection == "unknown" and sectionTabs.unknown or nil
	if keys == nil then
		if unknownTab and type(unknownTab.Refresh) == "function" then
			unknownTab.Refresh()
		end
		QueueRefresh(true)
		return
	end
	local set = model.KeySet(keys)
	if unknownTab and type(unknownTab.Reprice) == "function" then
		unknownTab.Reprice(set)
	end
	if buildOpen then
		QueueRefresh(true)
		return
	end
	local function Wait(id)
		if not repriceSet[id] then
			repriceSet[id] = true
			repriceIDs[#repriceIDs + 1] = id
		end
	end
	for _, id in ipairs(model.RecipesUsing(rows, set)) do
		Wait(id)
	end
	local queued = {}
	local queue = (Agio.CraftQueue and Agio.CraftQueue.GetQueue()) or {}
	for i = 1, #queue do
		local row = model.GetCachedRow(queue[i].recipeID)
		if row then
			queued[#queued + 1] = row
		end
	end
	for _, id in ipairs(model.RecipesUsing(queued, set)) do
		Wait(id)
	end
	if #repriceIDs > 0 then
		ScheduleReprice()
	end
end

-- The sections whose subtitle starts with the profession picker (the prototype's profPick): Ganancia, Fabricación and Sin
-- conocer. The picker is the shell's header picker (frame.headerPicker) while one of them shows, and the subtitle follows it;
-- the other sections have no picker, so their subtitle starts at the title's line.
local PICKER_SECTIONS = { profit = true, recipes = true, unknown = true }

---@param id string the section shown
local function SyncHeaderPicker(id)
	if not frame or not ui.profPicker then
		return
	end
	local on = PICKER_SECTIONS[id] == true
	ui.profPicker:SetShown(on)
	frame.headerPicker = on and ui.profPicker or nil
	frame:RelayoutShell()
end

--- A filter that the list reads changed: the list starts again at its top and the filter buttons are read again.
local function ApplyFilterChange()
	offset = 0
	Render()
	RefreshFilterButtons()
end

local function Build()
	if frame then
		return frame
	end
	local Theme = Agio.Theme
	local function TitleA() return SectionTitle("profit") end
	local function SubA() return SectionSubtitle("profit") end
	local function TitleB() return SectionTitle("recipes") end
	local function SubB() return SectionSubtitle("recipes") end
	local function TitleC() return SectionTitle("materials") end
	local function SubC() return SectionSubtitle("materials") end
	local function TitleD() return SectionTitle("alts") end
	local function SubD() return SectionSubtitle("alts") end
	local function SubE() return SectionSubtitle("unknown") end
	-- The shell (Theme.Window.Create): the title bar, the section header with its subtitle and its right-side text, the
	-- content, and the footer with the status. Escape does not close it: the window closes with the profession window.
	local asideBodyRef = nil
	local f = Theme.Window.Create({
		key = "advisor",
		layoutKey = LAYOUT_KEY,
		name = FRAME_NAME,
		escape = false,
		title = TitleText,
		sections = {
			{
				id = "profit",
				label = function() return T("tab_craft") end,
				short = function() return T("tab_craft") end,
				icon = "coin",
				title = TitleA,
				subtitle = SubA,
				count = function()
					return visibleRecipes
				end,
			},
			{
				id = "recipes",
				label = function() return T("tab_recipes") end,
				short = function() return T("adv_short_craft") end,
				icon = "hammer",
				title = TitleB,
				subtitle = SubB,
			},
			{
				id = "materials",
				label = function() return T("tab_materials") end,
				short = function() return T("tab_materials") end,
				rail = function() return T("adv_rail_materials") end,
				icon = "bag",
				title = TitleC,
				subtitle = SubC,
				aside = false,
			},
			{
				id = "alts",
				label = function() return T("tab_alts") end,
				short = function() return T("tab_alts") end,
				icon = "users",
				title = TitleD,
				subtitle = SubD,
			},
			{
				id = "unknown",
				label = function() return T("tab_unknown") end,
				short = function() return T("adv_short_unknown") end,
				icon = "search",
				title = function() return T("tab_unknown") end,
				subtitle = SubE,
			},
		},
		status = "",
		aside = function(body)
			asideBodyRef = body
		end,
		titleExtra = BuildTitleExtra,
		onSection = function(id)
			SyncHeaderPicker(id)
			if ShowSection then
				ShowSection(id)
			end
		end,
		onClose = function()
			Advisor.Close()
		end,
	})
	frame = f
	ui.pool = {}
	ui.hosts = {}
	ui.asideHosts = {}
	ui.tabs = sectionTabs
	f:Hide()
	-- The shell's title bar moves the window: the position is saved when the drag ends.
	f.titlebar:HookScript("OnDragStop", function()
		if f._persistLayout then
			f._persistLayout()
		end
	end)

	-- One host per section in the content and (except Materials) in the aside.
	for _, id in ipairs({ "profit", "recipes", "materials", "alts", "unknown" }) do
		local host = CreateFrame("Frame", nil, f.content)
		host:SetAllPoints(f.content)
		host:Hide()
		ui.hosts[id] = host
		if id ~= "materials" and asideBodyRef then
			local asideHost = CreateFrame("Frame", nil, asideBodyRef)
			asideHost:SetAllPoints(asideBodyRef)
			asideHost:Hide()
			ui.asideHosts[id] = asideHost
		end
	end
	BuildAside(ui.asideHosts.profit)

	-- The profession picker: the subtitle line of the sections that list one profession (SyncHeaderPicker shows it).
	ui.profPicker = CreateProfessionPicker(f.header)
	ui.profPicker:SetPoint("TOPLEFT", f.headerTitle, "BOTTOMLEFT", 0, -2)
	-- A text size change re-measures the pickers (the subtitle follows the picker's edge).
	Theme.OnFontsChanged(function()
		for i = 1, #profPickers do
			profPickers[i]:SetWidth(PickerWidth(profPickers[i]))
		end
	end)
	SyncHeaderPicker(activeSection)

	-- The Ganancia section: one row with the shared item search, the Filtros button and the refresh icon; then the recipe table.
	local body = ui.hosts.profit
	local row1 = CreateFrame("Frame", nil, body)
	row1:SetHeight(26)
	row1:SetPoint("TOPLEFT", body, "TOPLEFT", 8, -8)
	row1:SetPoint("TOPRIGHT", body, "TOPRIGHT", -8, -8)

	ui.reload = Agio.Kit.CreateIgnoreButton(row1, 20, T("adv_reload"), function()
		if Agio.UI.ProfessionsOverlay and type(Agio.UI.ProfessionsOverlay.ClearCache) == "function" then
			Agio.UI.ProfessionsOverlay.ClearCache()
		end
		Advisor.Refresh()
		Agio.Log("info", "prof.advisor", "reload.click", "Manual price reload requested")
	end, { iconName = "refresh", iconSize = 14, restAlpha = 0.7 })
	ui.reload:SetPoint("RIGHT", row1, "RIGHT", 0, 0)

	priceMode = StoredPriceMode()
	-- The Ganancia filters: Recetas (known or all), Precio (market or lowest, saved as a preference) and Mostrar (the
	-- presets, several at once: the recipes must pass every preset that is on).
	local profitGroups = {
		Filters.Single("adv_group_recipes", Filters.SCOPE, function() return showAll and "all" or "known" end, function(id)
			showAll = id == "all"
			Advisor.Refresh()
		end, "known"),
		Filters.Single("adv_group_price", Filters.PRICE, function() return priceMode end, function(id)
			priceMode = id == "market" and "market" or "min"
			local HS = Agio.UI and Agio.UI.HubSettings
			if HS and type(HS.SetByKey) == "function" then
				HS.SetByKey(PRICE_MODE_KEY, priceMode)
			end
			Advisor.Refresh()
		end, "min"),
		Filters.Multi("adv_group_show", Filters.PRESET, function(id) return presets[id] == true end, function(id)
			presets[id] = not presets[id]
			ApplyFilterChange()
		end, false),
	}
	ui.filters = Filters.Track(Theme.Choice.CreateFilterButton(row1, {
		text = function() return T("adv_filters") end,
		groups = profitGroups,
		height = 22,
	}))
	ui.filters:SetPoint("RIGHT", ui.reload, "LEFT", -8, 0)

	-- The shared item search (Widgets.SearchBox: the placeholder and the tooltip of every item search).
	ui.searchBox = Theme.Fields.CreateSearchBox(row1, { width = 200, height = 22, placeholder = Agio.Strings.T("theme", "search_placeholder"), tip = Agio.Strings.T("theme", "search_tip") })
	ui.searchBox:SetPoint("LEFT", row1, "LEFT", 0, 0)
	ui.searchBox:SetPoint("RIGHT", ui.filters, "LEFT", -8, 0)
	local function OnSearchChanged(self)
		local q = NormalizeQuery(self and self.GetText and self:GetText() or "")
		if q == searchQuery then
			return
		end
		searchQuery = q
		offset = 0
		Render()
	end
	-- HookScript: the search box's placeholder hook (Widgets.SearchBox) must keep running.
	ui.searchBox:HookScript("OnTextChanged", OnSearchChanged)

	-- The hint and the recipe count row under the list (the prototype's row inside the Ganancia section): it lives in
	-- the section content, not in the shell footer, because in tabs navigation the footer is the tab bar itself.
	local HINT_ROW_H = 18
	local hintRow = CreateFrame("Frame", nil, body)
	hintRow:SetHeight(HINT_ROW_H)
	hintRow:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", 8, 8)
	hintRow:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -8, 8)
	ui.hintCount = Theme.CreateText(hintRow, "dim", 11)
	ui.hintCount:SetPoint("RIGHT", hintRow, "RIGHT", 0, 0)
	ui.hintCount:SetJustifyH("RIGHT")
	ui.hintCount:SetWordWrap(false)
	ui.footLeft = Theme.CreateText(hintRow, "dim", 11)
	ui.footLeft:SetPoint("LEFT", hintRow, "LEFT", 0, 0)
	ui.footLeft:SetPoint("RIGHT", ui.hintCount, "LEFT", -8, 0)
	ui.footLeft:SetJustifyH("LEFT")
	ui.footLeft:SetWordWrap(false)

	local listPanel = CreateFrame("Frame", nil, body)
	listPanel:SetPoint("TOPLEFT", row1, "BOTTOMLEFT", 0, -6)
	listPanel:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -8, 8 + HINT_ROW_H + 6)
	Theme.Paint(listPanel, "panel")

	Theme.Windows.Register("advisor", {
		frame = f,
		close = function()
			f:Hide()
		end,
		relayout = function()
			ApplyLabels()
			Render()
		end,
	})
	-- The expanded row takes the accent at each paint: a palette change repaints the rows at once.
	Theme.OnChange(function()
		for i = 1, #ui.pool do
			if ui.pool[i]._kind then
				Advisor.PaintRow(ui.pool[i])
			end
		end
	end)

	local head = CreateFrame("Frame", nil, listPanel)
	head:SetHeight(20)
	head:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 4, -4)
	head:SetPoint("TOPRIGHT", listPanel, "TOPRIGHT", -4, -4)
	Theme.Paint(head, "table.header")
	ui.head = head
	ui.colRecipe = Theme.CreateText(head, "colhead")
	ui.colRecipe:SetPoint("LEFT", 20, 0)
	ui.colRecipe:SetJustifyH(Agio.Kit.GetGridHeaderAlign())
	ui.colRecipe:SetWordWrap(false)
	-- The scrolling part of the header: a clipped view from the pinned column's edge; the cells below scroll in it (on its
	-- child frame, which the clip reaches: a clipping frame does not clip the regions drawn on it).
	ui.headView = CreateFrame("Frame", nil, head)
	ui.headView:SetClipsChildren(true)
	local headStrip = CreateFrame("Frame", nil, ui.headView)
	headStrip:SetAllPoints(ui.headView)
	ui.headStrip = headStrip
	-- The header cells of the movable columns; their places come from Advisor.LayoutHeader.
	ui.colHdr = {}
	-- The hover frames of the headers: each shows its column's full name and meaning (placed by Advisor.LayoutHeader).
	ui.colHit = {}
	ui.colRecipeHit = CreateFrame("Frame", nil, head)
	Agio.Kit.InstallColumnTip(ui.colRecipeHit, function() return ColumnTip("recipe") end)
	-- Created in catalog order (not pairs order), so the window's children are the same in every session.
	for _, col in ipairs(Agio.GridColumns.Catalog(GRID_ID)) do
		local key = col.key
		if COL_W[key] ~= nil then
			local fs = Theme.CreateText(headStrip, "colhead")
			fs:SetWordWrap(false)
			fs:SetJustifyH(Agio.Kit.GetGridHeaderAlign())
			ui.colHdr[key] = fs
			local hit = CreateFrame("Frame", nil, headStrip)
			Agio.Kit.InstallColumnTip(hit, function() return ColumnTip(key) end)
			ui.colHit[key] = hit
		end
	end

	local box = CreateFrame("Frame", nil, listPanel)
	box:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
	box:SetPoint("BOTTOMRIGHT", listPanel, "BOTTOMRIGHT", -4, 4)
	box:SetClipsChildren(true)
	box:EnableMouseWheel(true)
	Theme.Paint(box, "inset")
	ui.box = box

	ui.viewport = CreateFrame("Frame", nil, box)
	ui.viewport:SetPoint("TOPLEFT", GRID_LEFT, -1)
	ui.viewport:SetPoint("BOTTOMRIGHT", -GRID_RIGHT, 1)
	ui.viewport:SetClipsChildren(true)

	ui.empty = Theme.CreateText(ui.viewport, "dim", 10)
	ui.empty:SetPoint("CENTER")

	if Agio.UI.CreateSlimScrollBar then
		ui.scroll = Agio.UI.CreateSlimScrollBar(box, {
			width = 5,
			onScroll = function(value)
				offset = math.floor(value + 0.5)
				Render()
			end,
		})
		if ui.scroll then
			ui.scroll:SetPoint("TOPRIGHT", box, "TOPRIGHT", -1, -1)
			ui.scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
		end
	end
	-- The horizontal bar under the rows: shown only while the columns are wider than the list (LayoutHeader).
	ui.hbar = GridHScroll.CreateBar(box, {
		onScroll = function(value)
			hOffset = value
			Render()
		end,
	})
	ui.hbar:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", GRID_LEFT, 1)
	ui.hbar:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -GRID_RIGHT, 1)
	box:SetScript("OnMouseWheel", function(_, delta)
		-- Shift + wheel scrolls the columns sideways, the wheel alone the rows.
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			ui.hbar:SetOffset(ui.hbar:GetOffset() - (delta or 0) * GridHScroll.WHEEL_STEP)
			return
		end
		offset = offset - (delta or 0) * 3
		Render()
	end)
	ui.viewport:SetScript("OnSizeChanged", Render)

	-- The context the Craft queue, Materials and Alts modules read from this window.
	local function UpdateChrome()
		UpdateHeader()
		UpdateStatus()
		if frame and frame.nav and type(frame.nav.Refresh) == "function" then
			frame.nav:Refresh()
		end
	end
	local ctx = {
		T = T,
		Theme = Theme,
		Filters = Filters,
		Advisor = Advisor,
		frame = f,
		GetRows = function()
			return rows
		end,
		GetRow = function(recipeID)
			return FindRow(recipeID)
		end,
		GetPriceOptions = function()
			local model = Model()
			local opts = model and model.PriceOptions() or {}
			opts.priceMode = priceMode
			return opts
		end,
		GetShowAll = function()
			return showAll
		end,
		SetShowAll = function(value)
			showAll = value == true
			Advisor.Refresh()
		end,
		SwitchSection = function(id)
			if frame then
				frame:SetSection(id)
			end
		end,
		SearchItem = function(itemID, name, qty)
			return Advisor.SearchItemInAH(itemID, name, qty)
		end,
		GetMaterials = function()
			return Advisor.GetQueueMaterials()
		end,
		UpdateChrome = UpdateChrome,
		Notify = Agio.Kit and Agio.Kit.Notify,
		managedItemInfo = true,
	}
	ui.context = ctx
	if Agio.UI and Agio.UI.QueueTab and type(Agio.UI.QueueTab.Create) == "function" and ui.asideHosts.recipes then
		sectionTabs.recipes = Agio.UI.QueueTab.Create(ui.hosts.recipes, ui.asideHosts.recipes, ctx)
	end
	if Agio.UI and Agio.UI.MaterialsTab and type(Agio.UI.MaterialsTab.Create) == "function" then
		sectionTabs.materials = Agio.UI.MaterialsTab.Create(ui.hosts.materials, ctx)
	end
	if Agio.UI and Agio.UI.AltsTab and type(Agio.UI.AltsTab.Create) == "function" and ui.asideHosts.alts then
		sectionTabs.alts = Agio.UI.AltsTab.Create(ui.hosts.alts, ui.asideHosts.alts, ctx)
	end
	if Agio.UI and Agio.UI.ProfUnknownTab and type(Agio.UI.ProfUnknownTab.Create) == "function" and ui.hosts.unknown then
		sectionTabs.unknown = Agio.UI.ProfUnknownTab.Create(ui.hosts.unknown, ui.asideHosts.unknown, ctx)
	end

	ShowSection = function(id)
		-- Leaving the Unknown tab stops its build in progress: the section shown next never waits for it.
		if activeSection == "unknown" and (id or "profit") ~= "unknown" and sectionTabs.unknown and sectionTabs.unknown.Cancel then
			sectionTabs.unknown.Cancel()
		end
		activeSection = id or "profit"
		for key, host in pairs(ui.hosts) do
			host:SetShown(key == activeSection)
		end
		for key, host in pairs(ui.asideHosts) do
			host:SetShown(key == activeSection)
		end
		local tab = sectionTabs[activeSection]
		if tab and type(tab.Refresh) == "function" then
			tab:Refresh()
		elseif activeSection == "profit" then
			Render()
		end
		UpdateChrome()
	end

	-- The live prices of the player's own house (Agio.PriceFeed): the rows that read a moved price follow it while the window
	-- is open. Subscribed once, here, after the shell has set its own OnShow script. Opening the window rebuilds its prices
	-- (Advisor.Open -> Refresh), so a change missed while it was closed needs no delivery on show.
	Agio.PriceFeed.Subscribe("professions", {
		frame = f,
		usesHouse = function(houseKey)
			return houseKey == Agio.AH.PlayerHouseKey()
		end,
		uses = function(key)
			local model = Model()
			return model ~= nil and model.UsesKey(key)
		end,
		interval = 0.5,
		readsOnShow = true,
		onChange = OnPricesChanged,
	})

	-- The shell's header and the labels are set now, so the window is complete before it is first shown.
	-- The guided tour's zones (UI/Tours/Professions.lua): the frames of each section, read live by the tour.
	f.tourParts = {
		profit = {
			picker = ui.profPicker,
			search = ui.searchBox,
			filters = ui.filters,
			reload = ui.reload,
			head = ui.head,
			rows = ui.box,
			detail = ui.aside and (ui.aside.container or ui.aside.content) or nil,
			gear = ui.gear,
		},
		recipes = sectionTabs.recipes and sectionTabs.recipes.tourParts or nil,
		materials = sectionTabs.materials and sectionTabs.materials.tourParts or nil,
		alts = sectionTabs.alts and sectionTabs.alts.tourParts or nil,
		unknown = sectionTabs.unknown and sectionTabs.unknown.tourParts or nil,
	}

	ApplyLabels()
	ShowSection(activeSection)
	return f
end

--- Builds the window hidden (the login prewarm), so opening it later only docks and shows it. The rows are not built
--- here: they list the recipes of the open profession (C_TradeSkillUI.GetAllRecipeIDs), so they need the window open.
---@return boolean built
function Advisor.Prewarm()
	if frame then
		return true
	end
	if not Model() or not Agio.Theme then
		return false
	end
	local f = Build()
	if f then
		f:Hide()
	end
	return f ~= nil
end

--- Shows the advisor.
function Advisor.Open()
	if not Model() then
		return
	end
	local f = Build()
	if not f then
		return
	end
	Dock(f)
	if activeSection ~= "profit" then
		f:SetSection("profit")
	end
	f:Show()
	Advisor.Refresh()
end

--- Hides the advisor.
function Advisor.Close()
	if frame then
		frame:Hide()
	end
	buildToken = buildToken + 1
	buildOpen = false
	ClearReprice()
	if sectionTabs.unknown and sectionTabs.unknown.Cancel then
		sectionTabs.unknown.Cancel()
	end
end

--- Brings the open advisor to the front. Its section, rows and place stay as they are.
function Advisor.Raise()
	if frame and frame:IsShown() and type(frame.Raise) == "function" then
		frame:Raise()
	end
end

--- The profession icon on the game's profession window (Agio.NativeReturn, docs/spec/08 section 3b). A closed advisor opens
--- for the profession that is open; an open one comes to the front and nothing else. When the advisor cannot open (no
--- advisor model, or the client names no open profession), a toast says so. Nothing happens in silence.
---@return boolean shown true when the advisor is shown after the call
function Advisor.OpenFromIcon()
	if Advisor.IsShown() then
		Advisor.Raise()
		Agio.Log("info", "prof.advisor", "icon.raise", "Profession icon: the open advisor comes to the front")
		return true
	end
	if Model() and ProfessionName() ~= "" then
		Advisor.Open()
		if Advisor.IsShown() then
			Agio.Log("info", "prof.advisor", "icon.open", "Profession icon: the advisor opened for the open profession")
			return true
		end
	end
	Agio.Log("warn", "prof.advisor", "icon.nodata", "Profession icon: the advisor cannot open, no profession data")
	Agio.Kit.Notify(T("prof_native_no_data"), "warn")
	return false
end

-- The icon on the game's profession window. The window loads on demand (Blizzard_Professions), so the icon is attached
-- when the window exists: at TRADE_SKILL_SHOW and after that addon loads.
local function AttachProfessionIcon()
	if not Agio.NativeReturn or not _G.ProfessionsFrame then
		return
	end
	Agio.SafeCall("prof.advisor", "icon.attach", function()
		Agio.NativeReturn.Attach({
			key = "prof",
			window = _G.ProfessionsFrame,
			tooltip = function() return T("prof_native_tip") end,
			isOn = function() return Agio.Modules.Enabled("Agio_Professions") end,
			-- The profession window's own maximise/minimise button (left of its X) when it is shown: the icon sits left of it.
			beside = { "MaximizeMinimize" },
			onClick = Advisor.OpenFromIcon,
		})
	end)
end

--- Forgets the session-only state: the built rows, the search, the filter presets, the recipe scope, the selection and the
--- expansion. The next build reads the client again. The section and the saved preferences (the price mode, read again from
--- the configuration) are not changed here. The QA tester calls it at Teardown, after the window is hidden.
function Advisor.ForgetSession()
	buildToken = buildToken + 1
	buildOpen = false
	ClearReprice()
	if sectionTabs.unknown and sectionTabs.unknown.Cancel then
		sectionTabs.unknown.Cancel()
	end
	if Model() and Model().ForgetUnknown then
		Model().ForgetUnknown()
	end
	showAll = false
	presets = { rent = false, craft = false, sell = false }
	searchQuery = ""
	selected = nil
	expanded = nil
	offset = 0
	rows = {}
	visibleRecipes = 0
	lastSignature = nil
	lastProfession = nil
	priceMode = StoredPriceMode()
	if ui.searchBox and ui.searchBox.SetText then
		ui.searchBox:SetText("")
	end
end

-- Back to the docked position and the default size (the saved layout was cleared by the caller).
--- Puts the window back at its docked position.
function Advisor.ResetLayout()
	if not frame then
		return
	end
	local def = Agio.Theme.Window.SIZES.advisor.def
	frame:SetSize(def[1], def[2])
	Dock(frame)
end

---@return boolean
function Advisor.IsShown()
	return frame ~= nil and frame:IsShown()
end

---@return table[]
function Advisor.GetRows()
	return rows
end

--- The row of a recipe (the visible list first, then the session cache), or nil.
---@param recipeID number|nil
---@return table|nil
function Advisor.GetRow(recipeID)
	if recipeID == nil then
		return nil
	end
	local row = FindRow(recipeID)
	if row then
		return row
	end
	local model = Model()
	if model and type(model.GetCachedRow) == "function" then
		return model.GetCachedRow(recipeID)
	end
	return nil
end

---@return boolean
function Advisor.GetShowAll()
	return showAll
end

---@return string
function Advisor.GetActiveSection()
	return activeSection
end

--- Shows one of the four sections ("profit", "recipes", "materials", "alts").
---@param id string
function Advisor.ShowSection(id)
	if frame and frame.SetSection then
		frame:SetSection(id)
	else
		activeSection = id or "profit"
	end
end

--- The aggregated materials of the queue: leaves (AH / NPC) and sub-recipes (Craft), with total purchase cost.
---@return table { leaves, crafts, rows, totalCost, leavesCount }
function Advisor.GetQueueMaterials()
	local model = Model()
	local CQ = Agio.CraftQueue
	if not model or type(model.GetQueueMaterials) ~= "function" or not CQ then
		return { leaves = {}, crafts = {}, rows = {}, totalCost = 0, leavesCount = 0 }
	end
	local opts = model.PriceOptions and model.PriceOptions() or {}
	opts.priceMode = priceMode
	return model.GetQueueMaterials(CQ.GetQueue(), opts, function(recipeID)
		return FindRow(recipeID) or (model.GetCachedRow and model.GetCachedRow(recipeID))
	end)
end

--- Sends one material to the Auction House reagent search (PROFESSION_REAGENTS_SEARCH, single-reagent payload).
--- AHFrame handles the search or refuses it with its toast when the Auction House is closed.
---@param itemID number
---@param name string|nil
---@param qty number|nil
---@return boolean sent
function Advisor.SearchItemInAH(itemID, name, qty)
	local id = tonumber(itemID)
	if not id or id <= 0 then
		return false
	end
	if qty ~= nil and (tonumber(qty) or 0) <= 0 then
		return false
	end
	local names = Agio.MODULES and Agio.MODULES.HubNames
	local itemName = (type(name) == "string" and name ~= "") and name
		or (names and type(names.Name) == "function" and names.Name(id))
		or ("i:" .. tostring(id))
	local payload = {
		recipeID = 0,
		name = itemName,
		reagents = {
			{
				itemID = id,
				itemKey = "i:" .. tostring(id),
				name = itemName,
				qty = math.max(1, math.floor(tonumber(qty) or 1)),
			},
		},
	}
	if not (Agio.Events and type(Agio.Events.Emit) == "function") then
		return false
	end
	Agio.Log("info", "prof.advisor", "reagents.item", "Single material search sent to the Auction House", {
		itemID = id,
	})
	Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", payload)
	if AHIsOpen() and Agio.Kit and type(Agio.Kit.Notify) == "function" then
		Agio.Kit.Notify(T("adv_search_item_started", itemName), "info")
	end
	return true
end

--- Sets the session search filter (used by the search box and unit tests).
---@param text string|nil
function Advisor.SetSearch(text)
	searchQuery = NormalizeQuery(text)
	offset = 0
	if ui.searchBox and ui.searchBox.GetText and ui.searchBox.SetText then
		local cur = NormalizeQuery(ui.searchBox:GetText())
		if cur ~= searchQuery then
			ui.searchBox:SetText(tostring(text or ""))
		end
	end
	Render()
end

-- PRICE_HISTORY_CHANGED: a stored price history changed, so the rows are rebuilt once (debounced). The live prices reach the
-- rows through Agio.PriceFeed instead.
local function OnPriceUpdate()
	if not frame or not frame:IsShown() or priceRefreshPending then
		return
	end
	priceRefreshPending = true
	local function Flush()
		priceRefreshPending = false
		if frame and frame:IsShown() then
			QueueRefresh(true)
		end
	end
	if _G.C_Timer and _G.C_Timer.After then
		_G.C_Timer.After(0.3, Flush)
	else
		Flush()
	end
end

local itemInfoPending = false
local function OnItemInfoReady(success)
	if success == false then
		return
	end
	if not frame or not frame:IsShown() or itemInfoPending then
		return
	end
	itemInfoPending = true
	local function Flush()
		itemInfoPending = false
		if not frame or not frame:IsShown() then
			return
		end
		if activeSection == "materials" and sectionTabs.materials and type(sectionTabs.materials.Refresh) == "function" then
			sectionTabs.materials.Refresh()
		elseif activeSection == "recipes" and sectionTabs.recipes and type(sectionTabs.recipes.Refresh) == "function" then
			sectionTabs.recipes.Refresh()
		elseif activeSection == "profit" then
			Render()
		end
	end
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(0.2, function()
			Agio.SafeCall("prof.advisor", "iteminfo.flush", Flush)
		end)
	else
		Flush()
	end
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("GET_ITEM_INFO_RECEIVED", function(_, _, success)
		OnItemInfoReady(success)
	end)
	Agio.Events.RegisterWoWEvent("TRADE_SKILL_SHOW", function()
		-- The advisor never opens by itself with WoW's profession window: only its minimap entry and the icon on that window
		-- open it (docs/spec/08). An open window refreshes its rows for the profession that opened.
		AttachProfessionIcon()
		if frame and frame:IsShown() then
			Agio.SafeCall("prof.advisor", "event.show", function()
				lastSignature = nil
				QueueRefresh(true)
			end)
		end
	end)
	Agio.Events.RegisterWoWEvent("TRADE_SKILL_CLOSE", function()
		Agio.SafeCall("prof.advisor", "event.close", Advisor.Close)
	end)
	Agio.Events.RegisterWoWEvent("ADDON_LOADED", function(_, addonName)
		if addonName == "Blizzard_Professions" then
			AttachProfessionIcon()
		end
	end)
	Agio.Events.RegisterWoWEvent("TRADE_SKILL_LIST_UPDATE", function()
		if frame and frame:IsShown() then
			QueueRefresh()
		end
	end)
	-- The rows bake in the AH cut (Auto): opening or closing the Auction House rebuilds them at once with the cut of the
	-- house that is open now. Forced, because the house is detected by the core's own handler of the same event.
	local function OnHouseChange()
		Agio.SafeCall("prof.advisor", "event.house", function()
			QueueRefresh(true)
		end)
	end
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", OnHouseChange)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", OnHouseChange)
end

-- The login prewarm: the window shell is built while the player logs in (see AdvisorModel.RunPrewarm). It starts on
-- PLAYER_LOGIN, or at once when this addon loads after the login (IsLoggedIn), as the Auction House prewarm does.
local prewarmStarted = false
local function StartPrewarm()
	if prewarmStarted then
		return
	end
	prewarmStarted = true
	local model = Model()
	if model and model.RunPrewarm then
		model.RunPrewarm({
			{ name = "advisor.frame", run = function(done)
				Advisor.Prewarm()
				done()
			end },
		})
	end
end
local itemInfoPending = false
local function OnItemInfoReady(success)
	if success == false then
		return
	end
	if not frame or not frame:IsShown() or itemInfoPending then
		return
	end
	itemInfoPending = true
	local function Flush()
		itemInfoPending = false
		if not frame or not frame:IsShown() then
			return
		end
		if activeSection == "materials" and sectionTabs.materials and type(sectionTabs.materials.Refresh) == "function" then
			sectionTabs.materials.Refresh()
		elseif activeSection == "recipes" and sectionTabs.recipes and type(sectionTabs.recipes.Refresh) == "function" then
			sectionTabs.recipes.Refresh()
		elseif activeSection == "profit" then
			Render()
		end
	end
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(0.2, function()
			Agio.SafeCall("prof.advisor", "iteminfo.flush", Flush)
		end)
	else
		Flush()
	end
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("GET_ITEM_INFO_RECEIVED", function(_, _, success)
		OnItemInfoReady(success)
	end)
	if _G.IsLoggedIn and _G.IsLoggedIn() then
		StartPrewarm()
	else
		Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", StartPrewarm)
	end
end

if Agio.Events and Agio.Events.On then
	local cfgEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED) or "CONFIG_CHANGED"
	Agio.Events.On(cfgEvent, function(key)
		if type(key) == "string" and key == PRICE_MODE_KEY then
			priceMode = StoredPriceMode()
			RefreshFilterButtons()
		end
		if frame and frame:IsShown() and type(key) == "string" and key:sub(1, 7) == "profHub" then
			lastSignature = nil
			QueueRefresh(true)
		end
	end)
	-- The columns shown and their order follow the configuration live: the header and the rows are placed again.
	Agio.Events.On(cfgEvent, function(key)
		if type(key) == "string" and (key == "profColumns" or key == "profColumnOrder" or key == "profColumnAlign") and frame and frame:IsShown() then
			Advisor.LayoutHeader()
			Render()
		end
	end)
	Agio.Events.On("PRICE_HISTORY_CHANGED", OnPriceUpdate)
	local infoEvent = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ITEM_INFO_LOADED) or "ITEM_INFO_LOADED"
	Agio.Events.On(infoEvent, function()
		OnItemInfoReady(true)
	end)
	-- The queue (and the checked material rows) changed: the Craft queue, Materials and the MaterialList follow live.
	if Agio.CraftQueue and Agio.CraftQueue.CHANGED_EVENT then
		Agio.Events.On(Agio.CraftQueue.CHANGED_EVENT, function()
			if not frame then
				return
			end
			local qtab = sectionTabs.recipes
			if qtab and type(qtab.OnQueueChanged) == "function" then
				qtab:OnQueueChanged()
			end
			local mtab = sectionTabs.materials
			if mtab and type(mtab.OnQueueChanged) == "function" then
				mtab:OnQueueChanged()
			end
			UpdateHeader()
			UpdateStatus()
			if frame.nav and type(frame.nav.Refresh) == "function" then
				frame.nav:Refresh()
			end
		end)
	end
	-- A character's professions, cooldowns or follow flag changed in the core registry: Alts follows live.
	if Agio.Characters and Agio.Characters.PROFESSIONS_EVENT then
		Agio.Events.On(Agio.Characters.PROFESSIONS_EVENT, function()
			if not frame then
				return
			end
			if activeSection == "alts" and sectionTabs.alts and type(sectionTabs.alts.Refresh) == "function" then
				sectionTabs.alts:Refresh()
			end
			UpdateHeader()
		end)
	end
end

-- The module's registration (Agio.Modules): its configuration page.
Agio.Modules.Register({
	key = "prof",
	addon = "Agio_Professions",
	configPage = {
		key = "prof",
		labelKey = "cfg_mod_prof",
		descKey = "cfg_desc_prof",
		order = 40,
		build = function(ctx) return Agio.UI.ConfigPages.Professions.Create(ctx) end,
	},
	-- The Professions Hub preferences (docs/spec/08-PROFESSIONS-HUB.md section 6) and the advisor grid columns
	-- (UI/Advisor.lua). profHubAHFeePct: 0 = Auto (the cut of the open house, Money.CurrentCutPct); 5, 10 or 15 = a manual cut.
	schema = {
		Agio.ConfigSchema.Field("profHubAHFeePct", Agio.Enums.ConfigKind.NUMBER, Agio.Enums.ConfigPage.PROFESSIONS, 0),
		Agio.ConfigSchema.Field("profHubMinDataAgeDays", Agio.Enums.ConfigKind.NUMBER, Agio.Enums.ConfigPage.PROFESSIONS, 7),
		Agio.ConfigSchema.Field("profHubPriceMode", Agio.Enums.ConfigKind.STRING, Agio.Enums.ConfigPage.PROFESSIONS, "min", { choices = { "market", "min" } }),
		Agio.ConfigSchema.Field("profColumns", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.PROFESSIONS,
			Agio.GridColumns.DefaultVisible("prof"), { booleanMap = true }),
		Agio.ConfigSchema.Field("profColumnOrder", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.PROFESSIONS,
			Agio.GridColumns.DefaultOrder("prof")),
		Agio.ConfigSchema.Field("profColumnAlign", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.PROFESSIONS,
			Agio.GridColumns.DefaultAlign("prof")),
		Agio.ConfigSchema.Field("profQueue", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
		Agio.ConfigSchema.Field("profMatChecked", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
	},
})

-- The minimap menu entry "Profesiones" opens the Professions window (the profit advisor).
Agio.Modules.RegisterMinimapMenuEntry({
	key = "prof",
	ns = "prof",
	labelKey = "menu_professions",
	icon = "menu_professions",
	order = 50,
	onClick = Advisor.Open,
})

return Advisor
