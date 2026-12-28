-- Craft queue: the craft queue table and its side panel (QueueTab.lua, SPEC 17.6, D9, D23).
-- The queue lives per character in CraftQueue (Agio.db.profQueue); every mutation emits PROFESSIONS_QUEUE_CHANGED so
-- this tab, Materials and the floating MaterialList follow live. "Craft Next" calls CraftQueue.CraftNext
-- directly from its click: one craft per click, with the profession window open.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local QueueTab = {}
Agio.UI.QueueTab = QueueTab

local ROW_H = 24
local ASIDE_W = 248
-- The empty queue's message (icon and text) takes this band under the title; the buttons go under it.
local QUEUE_EMPTY_TOP, QUEUE_EMPTY_H = 22, 56
local ASIDE_LINE_H = 19
local COST_W = 92
local GAIN_W = 104
local QUEUE_W = 128
-- Column order of the scrolling part: 1 cost, 2 profit, 3 queue. The recipe name is pinned on the left (its icon, then the
-- text) and the columns sit right-aligned when they fit; otherwise they scroll sideways inside a clipped view (GridHScroll).
local COL_W = { COST_W, GAIN_W, QUEUE_W }
local CELL_GAP = 6
local ICON_LEFT, ICON_SIZE = 6, 16
local NAME_LEFT = ICON_LEFT + ICON_SIZE + 6
-- The name column is at least NAME_MIN_W wide while the columns scroll, and grows to the longest name (plus NAME_PAD) up to
-- NAME_MAX_SHARE of the table, so the names read in full where there is room. When all the columns fit, the name takes the rest.
local NAME_MIN_W, NAME_PAD, NAME_MAX_SHARE = 160, 4, 0.6
-- The rows and the header inset inside the list box: 1 px on the left, and the vertical bar's gutter on the right.
local VIEW_LEFT, VIEW_RIGHT = 1, 8
local BAR_GAP = 4

local FitCell = Agio.Theme.FitCell

--- Plans the columns for the width the table has. The name is pinned on the left; the scrolling columns start at `viewLeft`
--- and `colX` gives each one's left edge measured from the table's left edge (GridHScroll.CellX takes it from there).
---@param availW number width of the header and of the rows
---@param longestW number width of the longest name of the list, as one line
---@return table layout { plan, nameW, viewLeft, colX, contentW }
local function PlanColumns(availW, longestW)
	local scrollWidths = {}
	for i = 1, #COL_W do
		scrollWidths[i] = COL_W[i] + CELL_GAP
	end
	local nameMin = math.max(NAME_MIN_W, math.min(longestW + NAME_PAD, math.floor(availW * NAME_MAX_SHARE)))
	local plan = Agio.UI.GridHScroll.Plan(NAME_LEFT + nameMin + CELL_GAP, scrollWidths, availW)
	local colX, x = {}, plan.fixedW
	local contentW = 0
	for i = 1, #COL_W do
		colX[i] = x
		x = x + scrollWidths[i]
		contentW = contentW + scrollWidths[i]
	end
	return {
		plan = plan,
		nameW = plan.fixedW - CELL_GAP - NAME_LEFT,
		viewLeft = plan.fixedW,
		colX = colX,
		contentW = contentW,
	}
end

-- Craft Next refusals the player is told about (CraftQueue.CraftNext reasons, as the i18n key of their toast).
local CRAFT_REFUSED_KEYS = {
	invalid = "queue_craft_invalid",
	no_character = "queue_no_character",
	in_combat = "queue_enchant_in_combat",
	targeting = "queue_enchant_targeting",
	casting = "queue_enchant_casting",
	missing_tools = "queue_missing_tools",
	target_mismatch = "queue_enchant_target_mismatch",
	send_failed = "queue_craft_refused",
	no_api = "queue_craft_refused",
}

local function QualityColoredName(name, quality)
	local label = tostring(name or "")
	local q = tonumber(quality)
	if q and _G.ITEM_QUALITY_COLORS and _G.ITEM_QUALITY_COLORS[q] then
		local c = _G.ITEM_QUALITY_COLORS[q]
		if type(c.hex) == "string" and c.hex ~= "" then
			return c.hex .. label .. "|r"
		end
	end
	return label
end

---@class ProfQueueCraftButton: AgioThemeButton
---@field _disabled boolean|nil
---@field _tooltip string|nil

---@class ProfQueueEnchantSlot: Button
---@field _icon Texture
---@field _label FontString
---@field _clear ProfQueueIconButton
---@field _target table|nil
---@field _recipeID number|nil

---@class ProfQueueIconButton: Button
---@field _disabled boolean|nil
---@field _recipeID number|nil
---@field _tooltip string|nil
---@field _max number|nil

---@class ProfQueueCountInput: AgioThemeEditBox
---@field _recipeID number|nil
---@field _disabled boolean|nil
---@field _updating boolean|nil

---@class ProfQueueRow: Button
---@field _bg Texture
---@field _icon Texture
---@field _name FontString
---@field _cost FontString
---@field _gain FontString
---@field _countInput ProfQueueCountInput
---@field _qAdd ProfQueueIconButton
---@field _qSub ProfQueueIconButton
---@field _qMax ProfQueueIconButton
---@field _recipeID number|nil
---@field _view Frame clipped view of the scrolling columns (cost, profit and the queue cell)
---@field _cells Frame fills _view: the texts of the cost and the profit hang off it
---@field _qCell Frame the queue cell that holds the controls

---@param key string
---@return string
local function T(key, ...)
	return Agio.Strings.T("prof", key, ...)
end

---@param value number|nil
---@return string
local function Money(value)
	return Agio.Money.FormatCompact(tonumber(value) or 0)
end

---@param value number|nil
---@return string
local function SignedMoney(value)
	local v = tonumber(value) or 0
	if v > 0 then
		return "+" .. Money(v)
	end
	if v < 0 then
		return "-" .. Money(-v)
	end
	return Money(0)
end

---@param row table
---@return string
local function GainText(row)
	if not row or row.complete ~= true then
		return "—"
	end
	return SignedMoney(row.profit)
end

---@param itemID number|nil
---@return number|string
local function ItemIcon(itemID)
	local id = tonumber(itemID)
	if id and id > 0 then
		if Agio.Client.Has("GetItemIconByID") then
			local ok, icon = Agio.SafeCall("prof.queue", "icon", Agio.Client.GetItemIconByID, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
		if type(_G.GetItemIcon) == "function" then
			local ok, icon = Agio.SafeCall("prof.queue", "itemIcon", _G.GetItemIcon, id)
			if ok and icon and icon ~= 0 then
				return icon
			end
		end
	end
	return 134400
end

---@param a table
---@param b table
---@return boolean
local function QueueSort(a, b)
	local ca, cb = a.complete == true, b.complete == true
	if ca ~= cb then
		return ca
	end
	local pa, pb = tonumber(a.profit) or 0, tonumber(b.profit) or 0
	if pa ~= pb then
		return pa > pb
	end
	return tostring(a.name or ""):lower() < tostring(b.name or ""):lower()
end

---@param parent Frame
---@param text any
---@param width number
---@return AgioThemeButton|Button
local function Button(parent, text, width, onClick, guard)
	return Agio.Theme.Button.Create(parent, { text = text, width = width or 120, height = 22, onClick = onClick, guard = guard })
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
	box.icon:ClearAllPoints()
	box.icon:SetPoint("TOP", box, "CENTER", 0, total / 2)
	box.text:ClearAllPoints()
	box.text:SetPoint("TOP", box.icon, "BOTTOM", 0, -EMPTY_GAP)
end

---@class AgioQueueEmptyState: Frame
---@field icon Texture
---@field text FontString
---@field SetMessage fun(self: AgioQueueEmptyState, text: string)
--- An empty state with the icon `iconName` (a Theme.Icons name). SetMessage sets its text and centres it again; the box
--- must have its size before the first SetMessage.
---@param parent Frame
---@param iconName string
---@return AgioQueueEmptyState box
local function NewEmptyState(parent, iconName)
	local Theme = Agio.Theme
	local box = _G.CreateFrame("Frame", nil, parent)
	---@cast box AgioQueueEmptyState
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

---@param host Frame
---@param asideHost Frame
---@param ctx table
---@return table instance
function QueueTab.Create(host, asideHost, ctx)
	local CQ = Agio.CraftQueue
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel
	local Theme = Agio.Theme
	local self = {
		host = host,
		asideHost = asideHost,
		ctx = ctx,
		pool = {},
		offset = 0,
		hScrollOffset = 0, -- the horizontal offset of the scrolling columns (in pixels)
		layout = nil, -- the column plan of the last layout (PlanColumns)
		lines = {},
	}
	local GridHScroll = Agio.UI.GridHScroll

	-- A text that is never seen (its frame is transparent): it measures the full width of a name, which the cells cut.
	local measureHolder = CreateFrame("Frame", nil, host)
	measureHolder:SetSize(1, 1)
	measureHolder:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
	measureHolder:SetAlpha(0)
	local measureFs = Theme.CreateText(measureHolder, "cell")
	measureFs:SetWordWrap(false)
	measureFs:SetPoint("TOPLEFT", measureHolder, "TOPLEFT", 0, 0)

	--- The width of the longest name of the list, in one line.
	---@param list table the rows the table shows
	---@return number
	local function LongestName(list)
		local longest = 0
		for i = 1, #list do
			measureFs:SetText(list[i].name or "")
			longest = math.max(longest, Theme.MeasureText(measureFs, 0))
		end
		return longest
	end

	local function GetRecipeRow(recipeID)
		local row = ctx.GetRow and ctx.GetRow(recipeID) or nil
		if not row and Model and type(Model.GetCachedRow) == "function" then
			row = Model.GetCachedRow(recipeID)
		end
		if not row and Model and type(Model.BuildRow) == "function" then
			local opts = ctx.GetPriceOptions and ctx.GetPriceOptions() or nil
			row = Model.BuildRow(recipeID, opts)
		end
		return row
	end

	local function QueueItems()
		local queue = CQ and CQ.GetQueue() or {}
		local items = {}
		local totalCost, totalGain = 0, 0
		for i = 1, #queue do
			local entry = queue[i]
			local recipeID = tonumber(entry and entry.recipeID)
			local count = tonumber(entry and entry.count) or 0
			if recipeID and count > 0 then
				local row = GetRecipeRow(recipeID)
				local names = Agio.MODULES and Agio.MODULES.HubNames
				local name = row and row.name
					or (names and type(names.RecipeName) == "function" and names.RecipeName(recipeID))
					or tostring(recipeID)
				local cost = row and (tonumber(row.cost) or 0) or 0
				local gain = row and row.complete == true and (tonumber(row.profit) or 0) or nil
				items[#items + 1] = {
					recipeID = recipeID,
					count = count,
					name = name,
					cost = cost,
					gain = gain,
					row = row,
				}
				totalCost = totalCost + cost * count
				if gain then
					totalGain = totalGain + gain * count
				end
			end
		end
		return items, totalCost, totalGain
	end

	--- The subtitle of the section, after the profession picker: " · Queue: N recipes · total cost <money>" (the texts are in
	--- ProfessionsStrings; the leading separator follows the picker, as the prototype's profPick line).
	function self.Subtitle()
		local items, totalCost = QueueItems()
		return " · " .. T("queue_subtitle", #items, Money(totalCost))
	end

	-- First row: the Filtros button, whose one group is the Recetas filter (Conocidas or Todas, the same session state as
	-- Ganancia). The profession is in the subtitle line.
	local top = CreateFrame("Frame", nil, host)
	top:SetHeight(26)
	top:SetPoint("TOPLEFT", host, "TOPLEFT", 8, -8)
	top:SetPoint("TOPRIGHT", host, "TOPRIGHT", -8, -8)

	self.filters = ctx.Filters.Track(Theme.Choice.CreateFilterButton(top, {
		text = function() return T("adv_filters") end,
		groups = {
			ctx.Filters.Single("adv_group_recipes", ctx.Filters.SCOPE, function()
				return (ctx.GetShowAll and ctx.GetShowAll()) and "all" or "known"
			end, function(id)
				if ctx.SetShowAll then
					ctx.SetShowAll(id == "all")
				end
			end, "known"),
		},
		height = 22,
	}))
	self.filters:SetPoint("LEFT", top, "LEFT", 0, 0)

	local panel = CreateFrame("Frame", nil, host)
	panel:SetPoint("TOPLEFT", top, "BOTTOMLEFT", 0, -6)
	panel:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -8, 8)
	Theme.Paint(panel, "panel")

	local head = CreateFrame("Frame", nil, panel)
	head:SetHeight(20)
	head:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
	head:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)
	Theme.Paint(head, "table.header")

	-- The header: the recipe title is pinned in the table's view; the column titles sit in a clipped view that starts where the
	-- rows' scrolling view starts, so they scroll together with the cells.
	local hdrView = CreateFrame("Frame", nil, head)
	hdrView:SetPoint("TOPLEFT", head, "TOPLEFT", VIEW_LEFT, 0)
	hdrView:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", -VIEW_RIGHT, 0)
	hdrView:SetClipsChildren(true)
	local hdrScroll = CreateFrame("Frame", nil, head)
	hdrScroll:SetClipsChildren(true)
	-- The titles hang off a frame that fills the clipped view: a region is cut by the clip of its owner's parent.
	local hdrCells = CreateFrame("Frame", nil, hdrScroll)
	hdrCells:SetAllPoints(hdrScroll)

	local function HeaderText(text)
		local fs = Theme.CreateText(hdrCells, "colhead")
		fs:SetWordWrap(false)
		fs:SetJustifyH("RIGHT")
		fs:SetText(text)
		return fs
	end
	local hRecipe = Theme.CreateText(hdrView, "colhead")
	hRecipe:SetWordWrap(false)
	hRecipe:SetJustifyH("LEFT")
	hRecipe:SetText(T("adv_col_recipe"))
	local headerCols = {
		HeaderText(T("adv_col_cost")),
		HeaderText(T("adv_col_profit")),
		HeaderText(T("queue_col_queue")),
	}

	local box = CreateFrame("Frame", nil, panel)
	box:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
	box:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, 4)
	box:SetClipsChildren(true)
	box:EnableMouseWheel(true)
	Theme.Paint(box, "inset")

	local viewport = CreateFrame("Frame", nil, box)
	viewport:SetPoint("TOPLEFT", box, "TOPLEFT", VIEW_LEFT, -1)
	viewport:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -VIEW_RIGHT, 1)
	viewport:SetClipsChildren(true)
	self.viewport = viewport

	local empty = Theme.CreateText(viewport, "dim", 10)
	empty:SetPoint("CENTER")
	self.empty = empty

	if Agio.UI and Agio.UI.CreateSlimScrollBar then
		self.scroll = Agio.UI.CreateSlimScrollBar(box, {
			width = 5,
			onScroll = function(value)
				self.offset = math.floor(value + 0.5)
				self.Render()
			end,
		})
		if self.scroll then
			self.scroll:SetPoint("TOPRIGHT", box, "TOPRIGHT", -1, -1)
			self.scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
		end
	end

	-- The horizontal bar under the list, shown only while the columns are wider than the list (the prototype's .tw).
	local hBar = GridHScroll.CreateBar(panel, {
		onScroll = function(value)
			self.hScrollOffset = value
			self.Render()
		end,
	})
	hBar:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 4 + VIEW_LEFT, 4)
	hBar:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -(4 + VIEW_RIGHT), 4)

	box:SetScript("OnMouseWheel", function(_, delta)
		-- Shift + wheel scrolls the columns sideways, the wheel alone the rows.
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			hBar:SetOffset(hBar:GetOffset() - (delta or 0) * GridHScroll.WHEEL_STEP)
			return
		end
		self.offset = self.offset - (delta or 0) * 3
		self.Render()
	end)
	viewport:SetScript("OnSizeChanged", function()
		self.Render()
	end)

	--- Places one scrolling cell of a line (the header or a row view) in its column, shifted by the horizontal offset.
	---@param obj table the FontString or frame of the cell
	---@param view table the clipped view of the line
	---@param col number the column, 1 to #COL_W
	local function PlaceCell(obj, view, col)
		obj:ClearAllPoints()
		obj:SetPoint("LEFT", view, "LEFT", GridHScroll.CellX(self.layout.colX[col], self.layout.viewLeft, self.hScrollOffset), 0)
		obj:SetWidth(COL_W[col])
	end

	--- Places the recipe name of a line: pinned on the left, its width the one the layout gives it.
	---@param fs FontString
	---@param line table the header or a row
	local function PlaceName(fs, line)
		fs:ClearAllPoints()
		fs:SetPoint("LEFT", line, "LEFT", NAME_LEFT, 0)
		fs:SetWidth(self.layout.nameW)
	end

	--- Places the cells of one row: the name is pinned, the cost, the profit and the queue cell sit in the row's clipped view.
	---@param b ProfQueueRow
	local function LayoutRow(b)
		PlaceName(b._name, b)
		b._view:ClearAllPoints()
		b._view:SetPoint("TOPLEFT", b, "TOPLEFT", self.layout.viewLeft, 0)
		b._view:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
		PlaceCell(b._cost, b._cells, 1)
		PlaceCell(b._gain, b._cells, 2)
		PlaceCell(b._qCell, b._view, 3)
	end

	--- Plans the columns for the width the table has now, places the header and every row, and shows the horizontal bar
	--- when the columns are wider than the table.
	local function Layout(list)
		local availW = (head:GetWidth() or 0) - VIEW_LEFT - VIEW_RIGHT
		self.layout = PlanColumns(availW, LongestName(list))
		GridHScroll.Report("professions.queue", self.layout.plan)
		self.hScrollOffset = GridHScroll.ClampOffset(self.hScrollOffset, self.layout.plan.maxOffset)
		hBar:SetRange(self.layout.contentW, self.layout.plan.viewW)
		hBar:SetOffset(self.hScrollOffset, true)
		hBar:SetShown(not self.layout.plan.fits)
		-- The rows stop above the bar while the columns scroll.
		box:SetPoint("BOTTOMRIGHT", panel, "BOTTOMRIGHT", -4, self.layout.plan.fits and 4 or (4 + GridHScroll.BAR_H + BAR_GAP))

		PlaceName(hRecipe, hdrView)
		hdrScroll:ClearAllPoints()
		hdrScroll:SetPoint("TOPLEFT", head, "TOPLEFT", VIEW_LEFT + self.layout.viewLeft, 0)
		hdrScroll:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", -VIEW_RIGHT, 0)
		for i = 1, #headerCols do
			PlaceCell(headerCols[i], hdrCells, i)
		end
		for slot = 1, #self.pool do
			LayoutRow(self.pool[slot])
		end
	end

	-- Rows pool. The icon and the name are pinned; the cost, the profit and the queue cell scroll in the row's clipped view.
	---@param slot number
	---@return ProfQueueRow
	local function EnsureRow(slot)
		local b = self.pool[slot]
		if b then
			return b
		end
		b = CreateFrame("Button", nil, viewport)
		---@cast b ProfQueueRow
		b._bg = b:CreateTexture(nil, "BACKGROUND")
		b._bg:SetAllPoints()
		b._icon = b:CreateTexture(nil, "ARTWORK")
		b._icon:SetSize(ICON_SIZE, ICON_SIZE)
		b._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		b._icon:SetPoint("LEFT", ICON_LEFT, 0)
		b._name = Theme.CreateText(b, "cell")
		b._name:SetJustifyH("LEFT")
		b._name:SetWordWrap(false)
		b._view = CreateFrame("Frame", nil, b)
		b._view:SetClipsChildren(true)
		b._cells = CreateFrame("Frame", nil, b._view)
		b._cells:SetAllPoints(b._view)
		b._cost = Theme.CreateText(b._cells, "cell")
		b._cost:SetJustifyH("RIGHT")
		b._gain = Theme.CreateText(b._cells, "cell")
		b._gain:SetJustifyH("RIGHT")
		-- The queue cell: its controls sit right-aligned inside it.
		b._qCell = CreateFrame("Frame", nil, b._view)
		b._qCell:SetHeight(ROW_H)
		-- Digits only; the most it holds is the queue's limit (CraftQueue.MAX_COUNT). The Max icon is the bags' count, not a limit
		-- on the typed number: the queue plans the materials to buy.
		local countInput = Theme.Fields.CreateEditBox(b._view, { width = 34, height = 18, numeric = true, max = Agio.CraftQueue.MAX_COUNT })
		---@cast countInput ProfQueueCountInput
		b._countInput = countInput
		b._countInput:SetTextInsets(3, 3, 0, 0)
		b._countInput:SetAutoFocus(false)
		b._countInput:SetJustifyH("CENTER")
		b._countInput:HookScript("OnTextChanged", function(box, userInput)
			if not userInput or box._updating or box._disabled or not box._recipeID then
				return
			end
			if not Agio.CraftQueue or type(Agio.CraftQueue.SetCount) ~= "function" then
				return
			end
			local digits = tostring(box:GetText() or ""):match("%d+")
			local n = digits and tonumber(digits) or 0
			if Agio.CraftQueue.SetCount(box._recipeID, n) then
				self.Refresh()
			end
		end)
		b._countInput:SetScript("OnEnterPressed", function(box)
			box:ClearFocus()
		end)
		local qAdd = Agio.Kit.CreateIgnoreButton(b._view, 18, T("queue_add_tip"), function(btn)
			---@cast btn ProfQueueIconButton
			if btn._disabled or not Agio.CraftQueue or not btn._recipeID then
				return
			end
			Agio.CraftQueue.Add(btn._recipeID, 1)
			self.Refresh()
		end, { iconName = "plus", iconSize = 11, restAlpha = 0.75 })
		---@cast qAdd ProfQueueIconButton
		b._qAdd = qAdd
		local qMax = Agio.Kit.CreateIgnoreButton(b._view, 18, T("queue_max_tip", 0), function(btn)
			---@cast btn ProfQueueIconButton
			if btn._disabled or not Agio.CraftQueue or not btn._recipeID then
				return
			end
			Agio.CraftQueue.SetCount(btn._recipeID, btn._max or 0)
			self.Refresh()
		end, { iconName = "max", iconSize = 11, restAlpha = 0.75 })
		---@cast qMax ProfQueueIconButton
		b._qMax = qMax
		local qSub = Agio.Kit.CreateIgnoreButton(b._view, 18, T("queue_remove_tip"), function(btn)
			---@cast btn ProfQueueIconButton
			if btn._disabled or not Agio.CraftQueue or not btn._recipeID then
				return
			end
			Agio.CraftQueue.Remove(btn._recipeID, 1)
			self.Refresh()
		end, { iconName = "minus", iconSize = 11, restAlpha = 0.75 })
		---@cast qSub ProfQueueIconButton
		b._qSub = qSub
		-- The queue cell, right to left: the Max icon (materials in the bags only), plus, the typed number and minus.
		b._qMax:SetPoint("RIGHT", b._qCell, "RIGHT", -4, 0)
		b._qAdd:SetPoint("RIGHT", b._qMax, "LEFT", -2, 0)
		b._countInput:SetPoint("RIGHT", b._qAdd, "LEFT", -2, 0)
		b._qSub:SetPoint("RIGHT", b._countInput, "LEFT", -2, 0)
		b:SetScript("OnClick", nil)
		self.pool[slot] = b
		if self.layout then
			LayoutRow(b)
		end
		return b
	end

	--- Renders the queue recipe table.
	function self.Render()
		if not self.host then
			return
		end
		local source = ctx.GetRows and ctx.GetRows() or {}
		local list = {}
		for i = 1, #source do
			list[#list + 1] = source[i]
		end
		table.sort(list, QueueSort)
		Layout(list)
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = Agio.Theme.Window.SIZES.advisor.def[2] - 160
		end
		local visible = math.max(1, math.floor(viewH / ROW_H))
		local total = #list
		local maxOff = math.max(0, total - visible)
		if self.offset > maxOff then
			self.offset = maxOff
		end
		if self.offset < 0 then
			self.offset = 0
		end
		if self.scroll then
			self.scroll:SetRange(total, visible)
			self.scroll:SetOffset(self.offset, true)
		end
		empty:SetShown(total == 0)
		if total == 0 then
			empty:SetText(T("adv_empty"))
		end
		local queue = CQ and CQ.GetQueue() or {}
		local countOf = {}
		for i = 1, #queue do
			local rid = tonumber(queue[i].recipeID)
			if rid then
				countOf[rid] = (countOf[rid] or 0) + (tonumber(queue[i].count) or 0)
			end
		end
		local y = 0
		for slot = 1, visible do
			local row = list[self.offset + slot]
			local b = self.pool[slot] or EnsureRow(slot)
			---@cast b ProfQueueRow
			if not row then
				b:Hide()
			else
				local q = countOf[row.recipeID] or 0
				b:SetHeight(ROW_H)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + ROW_H
				b._recipeID = row.recipeID
				b._icon:SetTexture(ItemIcon(row.outputItemID))
				FitCell(b._name, row.name or "")
				b._cost:SetText(row.cost ~= nil and row.cost > 0 and Money(row.cost) or "—")
				b._gain:SetText(GainText(row))
				b._countInput._recipeID = row.recipeID
				b._countInput._disabled = row.complete ~= true
				b._countInput._updating = true
				local focused = type(b._countInput.HasFocus) == "function" and b._countInput:HasFocus()
				if not focused and b._countInput:GetText() ~= tostring(q) then
					b._countInput:SetText(tostring(q))
				end
				b._countInput._updating = false
				local max = 0
				if Model and type(Model.MaxCrafts) == "function" then
					local opts = ctx.GetPriceOptions and ctx.GetPriceOptions() or {}
					opts.tree = row.tree
					max = Model.MaxCrafts(row.recipeID, opts)
				end
				b._qMax._recipeID = row.recipeID
				b._qMax._max = max
				local canMax = row.complete == true and max > 0
				b._qMax._disabled = not canMax
				b._qMax._tooltip = row.complete ~= true and T("queue_add_disabled_tip") or (max > 0 and T("queue_max_tip", max) or T("queue_max_none"))
				b._qMax:SetAlpha(canMax and 1 or 0.35)
				b._qSub._recipeID = row.recipeID
				b._qSub._disabled = q <= 0
				b._qSub._tooltip = T("queue_remove_tip")
				b._qSub:SetAlpha(q > 0 and 1 or 0.35)
				b._qAdd._recipeID = row.recipeID
				b._qAdd._disabled = row.complete ~= true
				b._qAdd._tooltip = row.complete == true and T("queue_add_tip") or T("queue_add_disabled_tip")
				b._qAdd:SetAlpha(row.complete == true and 1 or 0.35)
				Agio.Theme.Stripe(b._bg, (self.offset + slot) % 2 == 0, 0.24, 0.10)
				b:Show()
			end
		end
		for i = visible + 1, #self.pool do
			self.pool[i]:Hide()
		end
	end

	-- Aside: queue lines, totals, the Craft Next, material list and Clear queue buttons.
	local aside = self
	aside.lines = {}
	aside.title = Theme.CreateText(asideHost, "section", 9)
	aside.title:SetText(T("craft_queue"))
	aside.title:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 0, 0)
	aside.emptyText = NewEmptyState(asideHost, "info")
	aside.totalCostL = Theme.CreateText(asideHost, "dim", 11)
	aside.totalCostL:SetJustifyH("LEFT")
	aside.totalCostV = Theme.CreateText(asideHost, "text", 11)
	aside.totalCostV:SetJustifyH("RIGHT")
	aside.totalGainL = Theme.CreateText(asideHost, "dim", 11)
	aside.totalGainL:SetJustifyH("LEFT")
	aside.totalGainV = Theme.CreateText(asideHost, "text", 11)
	aside.totalGainV:SetJustifyH("RIGHT")

	-- Enchant target slot (shown above Craft Next only when the next queued recipe is an enchant on an item).
	local slot = CreateFrame("Button", nil, asideHost) --[[@as ProfQueueEnchantSlot]]
	slot:SetSize(ASIDE_W, 32)
	Theme.Paint(slot, "inset")
	slot:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	slot._icon = slot:CreateTexture(nil, "ARTWORK")
	slot._icon:SetSize(22, 22)
	slot._icon:SetPoint("LEFT", slot, "LEFT", 5, 0)
	slot._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	slot._label = Theme.CreateText(slot, "text", 11)
	slot._label:SetJustifyH("LEFT")
	slot._label:SetWordWrap(false)
	slot._label:SetPoint("LEFT", slot._icon, "RIGHT", 6, 0)
	slot._label:SetPoint("RIGHT", slot, "RIGHT", -24, 0)
	local clearIcon = "x"
	slot._clear = Agio.Kit.CreateIgnoreButton(slot, {
		icon = clearIcon,
		size = 14,
		tooltip = T("queue_enchant_target_clear_tip"),
		onClick = function()
			if Agio.CraftQueue and type(Agio.CraftQueue.ClearEnchantTarget) == "function" then
				Agio.CraftQueue.ClearEnchantTarget()
			end
			self.RefreshAside()
		end,
	}) --[[@as ProfQueueIconButton]]
	slot._clear:SetPoint("RIGHT", slot, "RIGHT", -6, 0)
	local function OpenEnchantMenu()
		if not slot._recipeID or not Agio.CraftQueue or type(Agio.CraftQueue.GetEnchantCandidates) ~= "function" then
			return
		end
		if not Theme.Menu or type(Theme.Menu.Show) ~= "function" then
			return
		end
		local list = Agio.CraftQueue.GetEnchantCandidates(slot._recipeID)
		local menuItems = {}
		local function AppendGroup(headerKey, entries)
			menuItems[#menuItems + 1] = { header = T(headerKey) }
			if #entries == 0 then
				menuItems[#menuItems + 1] = { label = T("queue_enchant_no_items"), disabled = true }
				return
			end
			for i = 1, #entries do
				local entry = entries[i]
				local text = QualityColoredName(entry.name, entry.quality)
				if entry.hasEnchant then
					text = text .. " · " .. (entry.currentEnchant and T("queue_enchant_current", entry.currentEnchant) or T("queue_enchanted"))
				end
				menuItems[#menuItems + 1] = {
					label = text,
					icon = entry.icon,
					onClick = function()
						Agio.CraftQueue.SetEnchantTarget(entry)
						self.RefreshAside()
					end,
				}
			end
		end
		AppendGroup("queue_enchant_equipped", list.equipped or {})
		menuItems[#menuItems + 1] = { separator = true }
		AppendGroup("queue_enchant_bags", list.bags or {})
		Theme.Menu.Show(slot, menuItems)
	end
	slot:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			if Agio.CraftQueue and type(Agio.CraftQueue.ClearEnchantTarget) == "function" then
				Agio.CraftQueue.ClearEnchantTarget()
			end
			self.RefreshAside()
			return
		end
		local getCursor = _G["GetCursorInfo"]
		if type(getCursor) == "function" and getCursor() == "item" then
			if Agio.CraftQueue and type(Agio.CraftQueue.SetEnchantTargetFromCursor) == "function" then
				Agio.CraftQueue.SetEnchantTargetFromCursor()
				self.RefreshAside()
			end
			return
		end
		OpenEnchantMenu()
	end)
	slot:SetScript("OnReceiveDrag", function()
		if Agio.CraftQueue and type(Agio.CraftQueue.SetEnchantTargetFromCursor) == "function" then
			Agio.CraftQueue.SetEnchantTargetFromCursor()
			self.RefreshAside()
		end
	end)
	slot:SetScript("OnEnter", function()
		if slot._target and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
			Agio.Kit.ShowItemTooltip(slot, slot._target)
			if slot._target.hasEnchant and _G.GameTooltip then
				local warn = slot._target.currentEnchant
					and T("queue_enchant_will_replace", slot._target.currentEnchant)
					or T("queue_enchant_will_replace_unknown")
				if type(_G.GameTooltip.AddLine) == "function" then
					_G.GameTooltip:AddLine(warn, 1, 0.72, 0.25)
					if type(_G.GameTooltip.Show) == "function" then
						_G.GameTooltip:Show()
					end
				end
			end
		elseif Theme.Tooltip and type(Theme.Tooltip.Show) == "function" then
			Theme.Tooltip.Show(slot, T("queue_enchant_target_tip"))
		end
	end)
	slot:SetScript("OnLeave", function()
		if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
			Agio.Kit.HideItemTooltip()
		end
		if Theme.Tooltip and type(Theme.Tooltip.Hide) == "function" then
			Theme.Tooltip.Hide()
		end
	end)
	slot:Hide()
	aside.enchantSlot = slot

	local craftBtn = Button(asideHost, T("adv_craft_next"), ASIDE_W, function()
		if aside.craftBtn._disabled then
			return
		end
		if not Agio.CraftQueue then
			return
		end
		local queue = Agio.CraftQueue.GetQueue()
		local ok, reason = Agio.CraftQueue.CraftNext(queue)
		if not ok and reason == "empty" and Agio.Kit and Agio.Kit.Notify then
			Agio.Kit.Notify(T("queue_empty"), "info")
		end
		local refusedKey = CRAFT_REFUSED_KEYS[reason]
		local toolsNotified = reason == "missing_tools"
			and type(_G.PROFESSIONS_REQUIRED_TOOLS) == "string"
			and _G.PROFESSIONS_REQUIRED_TOOLS ~= ""
		if not ok and refusedKey and not toolsNotified and Agio.Kit and Agio.Kit.Notify then
			Agio.Kit.Notify(T(refusedKey), "warn")
		end
		self.Refresh()
	end, false) --[[@as ProfQueueCraftButton]] -- guard = false: CraftNext starts a craft (C_TradeSkillUI), a protected action on a hardware click.
	aside.craftBtn = craftBtn
	aside.craftBtn:HookScript("OnEnter", function()
		if aside.craftBtn._tooltip and Theme.Tooltip and type(Theme.Tooltip.Show) == "function" then
			Theme.Tooltip.Show(aside.craftBtn, aside.craftBtn._tooltip)
		end
	end)
	aside.craftBtn:HookScript("OnLeave", function()
		if Theme.Tooltip and type(Theme.Tooltip.Hide) == "function" then
			Theme.Tooltip.Hide()
		end
	end)
	aside.nextNote = Theme.CreateText(asideHost, "dim", 10)
	aside.nextNote:SetWidth(ASIDE_W)
	aside.nextNote:SetJustifyH("LEFT")
	aside.nextNote:SetWordWrap(true)
	aside.matsBtn = Button(asideHost, T("queue_btn_matlist"), ASIDE_W, function()
		if ctx.SwitchSection then
			ctx.SwitchSection("materials")
		end
	end)
	aside.clearBtn = Button(asideHost, T("queue_btn_clear"), ASIDE_W, function()
		if not Agio.CraftQueue then
			return
		end
		if Agio.CraftQueue.RecipeCount() == 0 then
			if Agio.Kit and Agio.Kit.Notify then
				Agio.Kit.Notify(T("queue_empty"), "info")
			end
			return
		end
		local function DoClear()
			Agio.CraftQueue.Clear()
			self.Refresh()
		end
		if Theme.Dialog and type(Theme.Dialog.Confirm) == "function" then
			Theme.Dialog.Confirm(T("queue_clear_title"), T("queue_clear_confirm"), DoClear)
		else
			DoClear()
		end
	end)

	local function AsideLine(i)
		local line = self.lines[i]
		if not line then
			line = {
				name = Theme.CreateText(asideHost, "text", 11),
				gain = Theme.CreateText(asideHost, "dim", 11),
			}
			line.name:SetJustifyH("LEFT")
			line.name:SetWordWrap(false)
			line.gain:SetJustifyH("RIGHT")
			self.lines[i] = line
		end
		return line
	end

	local function PlaceLeft(widget, y)
		widget:ClearAllPoints()
		widget:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 0, -y)
	end
	local function PlaceRight(widget, y)
		widget:ClearAllPoints()
		widget:SetPoint("TOPRIGHT", asideHost, "TOPRIGHT", 0, -y)
	end

	--- Updates the aside from the queue.
	function self.RefreshAside()
		local items, totalCost, totalGain = QueueItems()
		if #items == 0 then
			PlaceLeft(aside.emptyText, QUEUE_EMPTY_TOP)
			aside.emptyText:SetSize(ASIDE_W, QUEUE_EMPTY_H)
			aside.emptyText:SetMessage(T("queue_empty_hint"))
			aside.emptyText:Show()
			for i = 1, #self.lines do
				self.lines[i].name:Hide()
				self.lines[i].gain:Hide()
			end
			aside.totalCostL:Hide()
			aside.totalCostV:Hide()
			aside.totalGainL:Hide()
			aside.totalGainV:Hide()
			aside.enchantSlot:Hide()
			aside.craftBtn:SetText(T("adv_craft_next"))
			aside.craftBtn._disabled = false
			aside.craftBtn._tooltip = nil
			aside.craftBtn:SetAlpha(1)
			PlaceLeft(aside.craftBtn, QUEUE_EMPTY_TOP + QUEUE_EMPTY_H + 8)
			aside.craftBtn:Show()
			aside.nextNote:Hide()
			PlaceLeft(aside.matsBtn, QUEUE_EMPTY_TOP + QUEUE_EMPTY_H + 40)
			aside.matsBtn:Show()
			PlaceLeft(aside.clearBtn, QUEUE_EMPTY_TOP + QUEUE_EMPTY_H + 70)
			aside.clearBtn:Show()
			return
		end
		aside.emptyText:Hide()
		local y = 22
		for i = 1, #items do
			local item = items[i]
			local line = AsideLine(i)
			line.name:SetText(string.format("%s ×%d", tostring(item.name), item.count))
			line.gain:SetText(item.gain and SignedMoney(item.gain * item.count) or "—")
			PlaceLeft(line.name, y)
			PlaceRight(line.gain, y)
			line.name:Show()
			line.gain:Show()
			y = y + ASIDE_LINE_H
		end
		for i = #items + 1, #self.lines do
			self.lines[i].name:Hide()
			self.lines[i].gain:Hide()
		end
		y = y + 4
		aside.totalCostL:SetText(T("queue_total_cost"))
		aside.totalCostV:SetText(Money(totalCost))
		PlaceLeft(aside.totalCostL, y)
		PlaceRight(aside.totalCostV, y)
		aside.totalCostL:Show()
		aside.totalCostV:Show()
		y = y + ASIDE_LINE_H
		aside.totalGainL:SetText(T("queue_total_gain"))
		aside.totalGainV:SetText(SignedMoney(totalGain))
		PlaceLeft(aside.totalGainL, y)
		PlaceRight(aside.totalGainV, y)
		aside.totalGainL:Show()
		aside.totalGainV:Show()
		y = y + ASIDE_LINE_H + 8
		local firstRecipeID = items[1].recipeID
		local isEnchant = Agio.CraftQueue
			and type(Agio.CraftQueue.IsEnchantRecipe) == "function"
			and Agio.CraftQueue.IsEnchantRecipe(firstRecipeID)
		local mismatch = false
		if isEnchant then
			local target = type(Agio.CraftQueue.GetEnchantTarget) == "function" and Agio.CraftQueue.GetEnchantTarget() or nil
			aside.enchantSlot._recipeID = firstRecipeID
			aside.enchantSlot._target = target
			if target then
				aside.enchantSlot._icon:SetTexture(target.icon or ItemIcon(target.itemID))
				aside.enchantSlot._icon:Show()
				aside.enchantSlot._label:SetText(QualityColoredName(target.name, target.quality))
				aside.enchantSlot._label:ClearAllPoints()
				aside.enchantSlot._label:SetPoint("LEFT", aside.enchantSlot._icon, "RIGHT", 6, 0)
				aside.enchantSlot._label:SetPoint("RIGHT", aside.enchantSlot, "RIGHT", -24, 0)
				aside.enchantSlot._clear:Show()
				if type(Agio.CraftQueue.IsEnchantTargetValid) == "function" and not Agio.CraftQueue.IsEnchantTargetValid(firstRecipeID, target) then
					mismatch = true
				end
			else
				aside.enchantSlot._icon:Hide()
				aside.enchantSlot._label:SetText(T("queue_enchant_target_empty"))
				aside.enchantSlot._label:ClearAllPoints()
				aside.enchantSlot._label:SetPoint("LEFT", aside.enchantSlot, "LEFT", 8, 0)
				aside.enchantSlot._label:SetPoint("RIGHT", aside.enchantSlot, "RIGHT", -8, 0)
				aside.enchantSlot._clear:Hide()
			end
			PlaceLeft(aside.enchantSlot, y)
			aside.enchantSlot:Show()
			y = y + 38
			aside.craftBtn:SetText(T("adv_enchant_next"))
		else
			aside.enchantSlot:Hide()
			aside.craftBtn:SetText(T("adv_craft_next"))
		end
		aside.craftBtn._disabled = mismatch
		aside.craftBtn._tooltip = mismatch and T("queue_enchant_target_mismatch") or nil
		aside.craftBtn:SetAlpha(mismatch and 0.45 or 1)
		PlaceLeft(aside.craftBtn, y)
		aside.craftBtn:Show()
		y = y + 30
		if mismatch then
			aside.nextNote:SetText(T("queue_enchant_target_mismatch"))
		elseif isEnchant and aside.enchantSlot._target and aside.enchantSlot._target.hasEnchant then
			local warn = aside.enchantSlot._target.currentEnchant
				and T("queue_enchant_will_replace", aside.enchantSlot._target.currentEnchant)
				or T("queue_enchant_will_replace_unknown")
			aside.nextNote:SetText(warn)
		else
			aside.nextNote:SetText(T("queue_next_note", tostring(items[1].name)))
		end
		PlaceLeft(aside.nextNote, y)
		aside.nextNote:Show()
		y = y + 34
		PlaceLeft(aside.matsBtn, y)
		aside.matsBtn:Show()
		y = y + 30
		PlaceLeft(aside.clearBtn, y)
		aside.clearBtn:Show()
	end

	--- Redraws the table and the aside.
	function self.Refresh()
		if self.host and self.host.IsShown and not self.host:IsShown() then
			self.RefreshAside()
			return
		end
		self.RefreshAside()
		self.Render()
		if ctx.UpdateChrome then
			ctx.UpdateChrome()
		end
	end

	--- Called by Advisor when a queue/checked event arrives or the section is shown.
	function self.OnQueueChanged()
		if self.host and self.host.IsShown and self.host:IsShown() then
			self.RefreshAside()
			self.Render()
		else
			self.RefreshAside()
		end
	end

	-- The guided tour's zones (UI/Tours/Professions.lua): read live by the tour, never changed by it.
	self.tourParts = {
		filters = self.filters,
		head = head,
		rows = box,
		craft = self.craftBtn,
		matsBtn = self.matsBtn,
		clearBtn = self.clearBtn,
	}

	-- Place the aside once at build so nothing is left unanchored (empty queue state).
	self.RefreshAside()
	return self
end

return QueueTab
