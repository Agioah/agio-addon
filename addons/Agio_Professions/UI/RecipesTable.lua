-- Recipes table of the Professions window (RecipesTable.lua, SPEC §3, §4): grid columns, pooled rows, inline
-- expansion with totals & "Search materials (N)", pinned IN QUEUE controls, favorites, ignored recipes, and undo toast.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local RecipesTable = {}
Agio.UI.RecipesTable = RecipesTable

local ROW_H = 28
local LINE_H = 24
-- A reagent line whose name does not fit its room takes two lines: the row grows to fit them (the name wraps, it is never cut).
local LINE_H2 = 40
local COST_W, SALE_W, PROFIT_W, MKT_W = 92, 92, 104, 54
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
	},
})

local COL_W = { cost = COST_W, sale = SALE_W, profit = PROFIT_W, mkt = MKT_W }
local CELLS_ROW = { cost = true, sale = true, profit = true, mkt = true }
local CELLS_LINE = { cost = true, sale = true }
local CELLS_NONE = {}
-- The recipe name's room when the table scrolls: a name that does not fit wraps onto more lines (the row grows).
local RECIPE_MIN_W = 140
local COLUMN_GAP = 8 -- the one gap between two value columns
local COLUMN_MIN_W = 36
-- The queue cell: the Max button (small caps, 3 px a side around its text) and the input and the steps (16 px) beside it.
local QUEUE_BTN_H = 18
local QUEUE_BTN_FONT = "caps"
local QUEUE_TEXT_PAD = 6
local QUEUE_GAP = 2
local QUEUE_STEP_W = 16
local QUEUE_INPUT_W = 26
local CELL_GAP = 6
local ICON_X = 20
local ICON_SIZE = 20
local ICON_NAME_GAP = 5
local GRID_LEFT, GRID_RIGHT = 1, 8
local GRID_BAR_GAP = 3
local SELL_PER_DAY_MIN = 2.5
local FAV_KEY = "profFavorites"
local IGN_KEY = "profIgnored"
local SOURCE_KEY = { craft = "src_craft", vendor = "src_npc", ah = "src_ah" }
local UNDO_TOAST_SECONDS = 6

local HEADER_LABEL_KEY = {}
for _, entry in ipairs(Agio.GridColumns and Agio.GridColumns.Catalog(GRID_ID) or {}) do
	HEADER_LABEL_KEY[entry.key] = entry.labelKey
end

local FitCell = Agio.Theme.FitCell

---@class RecipesIgnoreBtn: Button
---@field _tooltip string|nil
---@field _icon Texture|nil

---@class RecipesQueueInput: AgioThemeEditBox
---@field _recipeID number|nil
---@field _updating boolean|nil
---@field _escaping boolean|nil
---@field _savedText string|nil
---@field _editRecipeID number|nil
---@field _editSaved string|nil

---@class RecipesRow: Button
---@field _bg Texture
---@field _arrow Texture
---@field _iconBox Frame
---@field _icon Texture
---@field _name FontString
---@field _profit FontString
---@field _mkt FontString
---@field _sale FontString
---@field _cost FontString
---@field _cells table<string, FontString>
---@field _view Frame
---@field _kind string|nil
---@field _idx integer|nil
---@field _row table|nil
---@field _totalRow table|nil
---@field _itemID number|nil
---@field _itemName string|nil
---@field _paintFav (fun(row: RecipesRow))|nil
---@field _favBtn Button|nil
---@field _favBase Texture|nil
---@field _favTex Texture|nil
---@field _favAllowed boolean|nil
---@field _favOn boolean|nil
---@field _ignBtn RecipesIgnoreBtn|nil
---@field _qPin Frame|nil
---@field _qMax AgioThemeComponentButton|nil
---@field _qAdd Button|nil
---@field _qInput RecipesQueueInput|nil
---@field _qSub Button|nil
---@field _findMatsBtn AgioThemeComponentButton|nil
---@field _maxCrafts number|nil

---@param key string
---@return string
local function T(key, ...)
	return Agio.Strings.T("prof", key, ...)
end

---@param key string
---@return string|nil
local function ColumnTip(key)
	for _, e in ipairs(Agio.GridColumns and Agio.GridColumns.Catalog(GRID_ID) or {}) do
		if e.key == key then
			return Agio.Kit.ColumnTipText(T(e.nameKey), e.helpKey and T(e.helpKey) or nil)
		end
	end
	return nil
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

---@param fs FontString
---@param text string
local function ValueCell(fs, text)
	fs:SetText(text)
	local c = Agio.Theme.Token(text == "—" and "muted" or "text")
	Agio.Theme.SetTextColor(fs, c[1], c[2], c[3], c[4])
end

---@param key string
---@return table
local function ReadIdMap(key)
	local cfg = Agio.Config
	local t = cfg and type(cfg.Get) == "function" and cfg.Get(key) or nil
	return type(t) == "table" and t or {}
end

---@param key string
---@param map table
local function WriteIdMap(key, map)
	local HS = Agio.UI and Agio.UI.HubSettings
	if HS and type(HS.SetByKey) == "function" then
		HS.SetByKey(key, map)
	end
end

---@param t table|nil
---@return table
local function CopyMap(t)
	local out = {}
	for k, v in pairs(t or {}) do
		out[k] = v
	end
	return out
end

---@param recipeID number|nil
---@return boolean
local function IsFavorite(recipeID)
	local id = tostring(tonumber(recipeID) or "")
	return id ~= "" and ReadIdMap(FAV_KEY)[id] == true
end

---@param recipeID number|nil
local function ToggleFavorite(recipeID)
	local num = tonumber(recipeID)
	if not num then
		return
	end
	local id = tostring(num)
	local map = CopyMap(ReadIdMap(FAV_KEY))
	if map[id] then
		map[id] = nil
	else
		map[id] = true
	end
	WriteIdMap(FAV_KEY, map)
	Agio.Log("info", "prof.advisor", "favorite.toggle", "Recipe favorite toggled", { recipeID = num, favorite = map[id] == true })
end

---@param recipeID number|nil
---@return boolean
local function IsIgnored(recipeID)
	local id = tostring(tonumber(recipeID) or "")
	return id ~= "" and ReadIdMap(IGN_KEY)[id] == true
end

---@return integer
local function IgnoredCount()
	local n = 0
	for _, v in pairs(ReadIdMap(IGN_KEY)) do
		if v == true then
			n = n + 1
		end
	end
	return n
end

---@param recipeID number|nil
---@param ignored boolean
local function SetIgnored(recipeID, ignored)
	local num = tonumber(recipeID)
	if not num then
		return
	end
	local id = tostring(num)
	local map = CopyMap(ReadIdMap(IGN_KEY))
	if ignored then
		map[id] = true
	else
		map[id] = nil
	end
	WriteIdMap(IGN_KEY, map)
	Agio.Log("info", "prof.advisor", ignored and "recipe.ignore" or "recipe.restore", "Recipe ignored state changed", {
		recipeID = num,
		ignored = ignored == true,
	})
end

--- Distinct materials the Auction House sells across every craft-tree depth.
---@param r table|nil
---@return integer
function RecipesTable.AHMaterialCount(r)
	if type(r) ~= "table" then
		return 0
	end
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

---@param listPanel Frame
---@param frame Frame
---@param deps table
---@return table instance
function RecipesTable.Create(listPanel, frame, deps)
	local Theme = Agio.Theme
	local GridHScroll = Agio.UI.GridHScroll

	local pool = {} ---@type RecipesRow[]
	local flat = {}
	local expanded = nil ---@type number|nil
	local offset = 0
	local visibleRecipes = 0
	local showIgnored = false
	local maxCraftsCache = {} ---@type table<number, number>

	local shownMovable, shownSet = {}, {}
	local colW = {}
	local gridFixedW = RECIPE_MIN_W
	-- The queue cell: the Max button is as wide as its widest "Max N" of the list (at least "Max 9") plus QUEUE_TEXT_PAD; the plus,
	-- the input and the minus sit beside it. QueueWidths sets both widths; ComputeGrid calls it with the counts of the shown rows.
	local queueMaxW, queuePinW = 40, 104
	local queueProbe = nil
	local function QueueWidths(counts)
		if not queueProbe then
			queueProbe = Theme.CreateText(frame, QUEUE_BTN_FONT)
			queueProbe:SetAlpha(0)
		end
		local widest, seen = 0, {}
		local function Take(n)
			if seen[n] then
				return
			end
			seen[n] = true
			queueProbe:SetText(T("adv_max_btn", n))
			widest = math.max(widest, Theme.MeasureText(queueProbe, 0) or 0)
		end
		Take(9)
		for _, n in ipairs(counts or {}) do
			Take(n)
		end
		queueMaxW = math.max(32, math.ceil(widest) + QUEUE_TEXT_PAD)
		queuePinW = queueMaxW + 3 * QUEUE_GAP + 2 * QUEUE_STEP_W + QUEUE_INPUT_W
	end
	QueueWidths(nil)
	local gridScrollW = 0
	local gridColX = {}
	local hOffset = 0
	local gridBottom = 1
	local measureCell, measureHead = nil, nil

	-- Header -------------------------------------------------------------------
	local head = CreateFrame("Frame", nil, listPanel)
	head:SetHeight(20)
	head:SetPoint("TOPLEFT", listPanel, "TOPLEFT", 4, -4)
	head:SetPoint("TOPRIGHT", listPanel, "TOPRIGHT", -4, -4)
	Theme.Paint(head, "table.header")

	local colRecipe = Theme.CreateText(head, "colhead")
	colRecipe:SetPoint("LEFT", 20, 0)
	colRecipe:SetJustifyH(Agio.Kit.GetGridHeaderAlign())
	colRecipe:SetWordWrap(false)

	local headView = CreateFrame("Frame", nil, head)
	headView:SetClipsChildren(true)
	local headStrip = CreateFrame("Frame", nil, headView)
	headStrip:SetAllPoints(headView)

	local colHdr = {}
	local colHit = {}
	local colRecipeHit = CreateFrame("Frame", nil, head)
	Agio.Kit.InstallColumnTip(colRecipeHit, function() return ColumnTip("recipe") end)
	for _, col in ipairs(Agio.GridColumns.Catalog(GRID_ID)) do
		local key = col.key
		if COL_W[key] ~= nil then
			local fs = Theme.CreateText(headStrip, "colhead")
			fs:SetWordWrap(false)
			fs:SetJustifyH(Agio.Kit.GetGridHeaderAlign())
			colHdr[key] = fs
			local hit = CreateFrame("Frame", nil, headStrip)
			Agio.Kit.InstallColumnTip(hit, function() return ColumnTip(key) end)
			colHit[key] = hit
		end
	end

	local colQueue = Theme.CreateText(head, "colhead")
	colQueue:SetJustifyH("RIGHT")
	colQueue:SetWordWrap(false)
	colQueue:SetText(T("queue_col_queue"))

	-- List box, viewport, scrollbars -------------------------------------------
	local box = CreateFrame("Frame", nil, listPanel)
	box:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -2)
	box:SetPoint("BOTTOMRIGHT", listPanel, "BOTTOMRIGHT", -4, 4)
	box:SetClipsChildren(true)
	box:EnableMouseWheel(true)
	Theme.Paint(box, "inset")

	local viewport = CreateFrame("Frame", nil, box)
	viewport:SetPoint("TOPLEFT", GRID_LEFT, -1)
	viewport:SetPoint("BOTTOMRIGHT", -GRID_RIGHT, 1)
	viewport:SetClipsChildren(true)

	local empty = Theme.CreateText(viewport, "dim", 10)
	empty:SetPoint("CENTER")

	local Render, EnsureRow, LayoutColumns
	-- Name measurement caches: cleared on font, skin or language change.
	local nameWidthCache = {} ---@type table<string, number>
	local wrapHeightCache = {} ---@type table<string, number>
	local lastHeights = {} ---@type number[]
	local lastLayoutW, lastLayoutVis = nil, nil
	local sizingDirty = false

	local function ClearMeasureCaches()
		nameWidthCache = {}
		wrapHeightCache = {}
		measuredSig = nil
	end
	if Theme.Text and type(Theme.Text.OnFontsChanged) == "function" then
		Theme.Text.OnFontsChanged(ClearMeasureCaches)
	end
	if type(Theme.OnChange) == "function" then
		Theme.OnChange(ClearMeasureCaches)
	end

	local scroll = nil
	if Agio.UI.CreateSlimScrollBar then
		scroll = Agio.UI.CreateSlimScrollBar(box, {
			width = 5,
			onScroll = function(value)
				offset = math.floor(value + 0.5)
				Render()
			end,
		})
		if scroll then
			scroll:SetPoint("TOPRIGHT", box, "TOPRIGHT", -1, -1)
			scroll:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -1, 1)
		end
	end

	local hbar = GridHScroll.CreateBar(box, {
		onScroll = function(value)
			hOffset = value
			Render()
		end,
	})
	hbar:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", GRID_LEFT, 1)
	hbar:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -GRID_RIGHT, 1)
	box:SetScript("OnMouseWheel", function(_, delta)
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			hbar:SetOffset(hbar:GetOffset() - (delta or 0) * GridHScroll.WHEEL_STEP)
			return
		end
		offset = offset - (delta or 0) * 3
		Render()
	end)

	local function PlaceHeader(plan)
		colRecipe:SetJustifyH(Agio.GridColumns.Justify(Agio.GridColumns.AlignOf(GRID_ID, "recipe")))
		colRecipe:ClearAllPoints()
		colRecipe:SetPoint("LEFT", head, "LEFT", GRID_LEFT + ICON_X, 0)
		colRecipe:SetPoint("RIGHT", head, "LEFT", GRID_LEFT + gridFixedW - CELL_GAP, 0)
		colRecipeHit:ClearAllPoints()
		colRecipeHit:SetAllPoints(colRecipe)

		headView:ClearAllPoints()
		headView:SetPoint("TOPLEFT", head, "TOPLEFT", GRID_LEFT + gridFixedW, 0)
		headView:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", -2 * GRID_RIGHT - queuePinW, 0)
		colQueue:ClearAllPoints()
		colQueue:SetPoint("RIGHT", head, "RIGHT", -2 * GRID_RIGHT, 0)
		colQueue:SetWidth(queuePinW)
		colQueue:SetText(T("queue_col_queue"))
		colQueue:Show()

		for i = 1, #shownMovable do
			local key = shownMovable[i]
			local fs = colHdr[key]
			fs:ClearAllPoints()
			fs:SetPoint("LEFT", headStrip, "LEFT", GridHScroll.CellX(gridFixedW + gridColX[key], gridFixedW, hOffset), 0)
			fs:SetWidth(colW[key])
			fs:SetJustifyH(Agio.GridColumns.Justify(Agio.GridColumns.AlignOf(GRID_ID, key)))
			fs:Show()
			colHit[key]:ClearAllPoints()
			colHit[key]:SetAllPoints(fs)
			colHit[key]:Show()
		end
		for key, fs in pairs(colHdr) do
			if not shownSet[key] then
				fs:Hide()
				colHit[key]:Hide()
			end
		end

		hbar:SetRange(gridScrollW, plan.viewW)
		hbar:SetOffset(hOffset, true)
		hbar:SetShown(not plan.fits)
		if plan.fits then
			hbar:Hide()
		end
		gridBottom = plan.fits and 1 or (1 + GridHScroll.BAR_H + GRID_BAR_GAP)
		viewport:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -GRID_RIGHT, gridBottom)
	end

	local function CountVisible(viewH, heights)
		local total = #flat
		local visible, acc = 0, 0
		for i = offset + 1, total do
			local h = heights[i] or ROW_H
			if visible > 0 and acc + h > viewH then
				break
			end
			acc = acc + h
			visible = visible + 1
		end
		return visible
	end

	local function LightLayout()
		local availW = (viewport:GetWidth() or 0) - GRID_RIGHT - queuePinW
		if availW < RECIPE_MIN_W then
			availW = RECIPE_MIN_W
		end
		local slots = {}
		local x = 0
		for i = 1, #shownMovable do
			local s = (colW[shownMovable[i]] or COLUMN_MIN_W) + COLUMN_GAP
			slots[i] = s
			gridColX[shownMovable[i]] = x
			x = x + s
		end
		local plan = GridHScroll.Plan(RECIPE_MIN_W, slots, availW)
		hOffset = GridHScroll.ClampOffset(hOffset, plan.maxOffset)
		gridFixedW = plan.fixedW
		gridScrollW = x
		local viewH = (box:GetHeight() or 0) - 1 - gridBottom
		if viewH < ROW_H then
			viewH = Theme.Window.SIZES.advisor.def[2] - 130
		end
		local curW = math.floor((viewport:GetWidth() or 0) + 0.5)
		local visible = CountVisible(viewH, lastHeights)
		if curW == lastLayoutW and visible == lastLayoutVis then
			return
		end
		lastLayoutW, lastLayoutVis = curW, visible
		PlaceHeader(plan)
		local total = #flat
		if scroll then
			scroll:SetRange(total, math.max(1, visible))
			scroll:SetOffset(offset, true)
		end
		local y = 0
		for slot = 1, visible do
			local entry = flat[offset + slot]
			local b = pool[slot] or EnsureRow(slot)
			if not entry then
				b:Hide()
			else
				local h = lastHeights[offset + slot] or ROW_H
				b:SetHeight(h)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + h
				LayoutColumns(b)
				b:Show()
			end
		end
		for i = visible + 1, #pool do
			pool[i]:Hide()
		end
	end

	viewport:SetScript("OnSizeChanged", function()
		if Theme.Window and Theme.Window.IsSizing and Theme.Window.IsSizing(viewport) then
			if not sizingDirty then
				sizingDirty = true
				viewport:SetScript("OnUpdate", function(self)
					self:SetScript("OnUpdate", nil)
					sizingDirty = false
					LightLayout()
				end)
			end
			LightLayout()
			return
		end
		local curW = math.floor((viewport:GetWidth() or 0) + 0.5)
		local viewH = (box:GetHeight() or 0) - 1 - gridBottom
		if viewH < ROW_H then
			viewH = Theme.Window.SIZES.advisor.def[2] - 130
		end
		local visible = CountVisible(viewH, lastHeights)
		if curW == lastLayoutW and visible == lastLayoutVis then
			return
		end
		Render()
	end)

	if Theme.Window and Theme.Window.OnSizingEnd then
		Theme.Window.OnSizingEnd(frame, function()
			viewport:SetScript("OnUpdate", nil)
			sizingDirty = false
			lastLayoutW, lastLayoutVis = nil, nil
			Render()
		end)
	end

	-- Floating Undo toast (no permanent banner) --------------------------------
	local undoRecipeID = nil ---@type number|nil
	local undoName = nil ---@type string|nil
	local undoToken = 0
	local undoToast = Theme.Toast.Create(frame, "warn", "")
	undoToast:SetSize(340, 38)
	undoToast:SetPoint("BOTTOM", listPanel, "BOTTOM", 0, 10)
	if undoToast.SetFrameLevel and listPanel.GetFrameLevel then
		undoToast:SetFrameLevel((listPanel:GetFrameLevel() or 1) + 25)
	end
	local undoBtn = Theme.Button.Create(undoToast, {
		variant = "small",
		text = T("adv_undo"),
		height = 22,
		onClick = function()
			if undoRecipeID then
				SetIgnored(undoRecipeID, false)
				undoToken = undoToken + 1
				undoRecipeID = nil
				undoName = nil
				undoToast:Hide()
				Render()
			end
		end,
	})
	undoBtn:SetPoint("RIGHT", undoToast, "RIGHT", -10, 0)
	undoToast.text:ClearAllPoints()
	undoToast.text:SetPoint("LEFT", undoToast, "LEFT", 14, 0)
	undoToast.text:SetPoint("RIGHT", undoBtn, "LEFT", -8, 0)
	undoToast.text:SetWordWrap(false)
	undoToast:Hide()

	local function ClearUndoToast()
		undoToken = undoToken + 1
		undoRecipeID = nil
		undoName = nil
		if undoToast then
			undoToast:Hide()
		end
	end

	---@param recipeID number
	---@param name string|nil
	local function ShowUndoToast(recipeID, name)
		undoRecipeID = recipeID
		undoName = tostring(name or recipeID)
		undoToken = undoToken + 1
		local tok = undoToken
		undoToast.text:SetText(T("adv_ign_toast", undoName))
		undoBtn:SetText(T("adv_undo"))
		undoToast:Show()
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(UNDO_TOAST_SECONDS, function()
				if tok == undoToken and undoToast then
					undoRecipeID = nil
					undoName = nil
					undoToast:Hide()
				end
			end)
		end
	end

	-- MaxCrafts cache ----------------------------------------------------------
	local function InvalidateMaxCrafts()
		maxCraftsCache = {}
	end

	---@param r table|nil
	---@return number
	local function GetMaxCrafts(r)
		if not r or not r.recipeID then
			return 0
		end
		local cached = maxCraftsCache[r.recipeID]
		if cached ~= nil then
			return cached
		end
		local model = deps.Model and deps.Model()
		local val = (model and model.MaxCrafts and model.MaxCrafts(r.recipeID, { tree = r.tree })) or 0
		maxCraftsCache[r.recipeID] = val
		return val
	end

	-- Grid layout --------------------------------------------------------------
	local function ReadColumns()
		shownMovable, shownSet = {}, {}
		local GC = Agio.GridColumns
		if not GC then
			return
		end
		local visible = GC.Visible(GRID_ID)
		for i = 1, #visible do
			local key = visible[i].key
			if key ~= FIXED_KEY then
				shownMovable[#shownMovable + 1] = key
				shownSet[key] = true
			end
		end
	end

	-- The text a recipe row draws in a shown column (the strings Render writes).
	local COLUMN_TEXT = {
		cost = function(r) return r.cost > 0 and Agio.Money.FormatCompact(r.cost) or "—" end,
		sale = function(r) return r.sale > 0 and Agio.Money.FormatCompact(r.sale) or "—" end,
		profit = function(r) return ProfitText(r) end,
		mkt = function(r) return MarketPctText(r) end,
	}
	local measuredSig = nil -- the texts and labels the widths were measured for

	--- The width of each shown column: its widest text over every recipe row of the list (not only the visible ones) and
	--- its header label. Measured again only when a text or a label changes, so a column does not move while the list scrolls.
	local function MeasureColumns()
		if not measureCell then
			if not frame then
				return
			end
			measureCell = Theme.CreateText(frame, "cell")
			measureHead = Theme.CreateText(frame, "colhead")
			measureCell:SetAlpha(0)
			measureHead:SetAlpha(0)
		end
		if not (measureCell and measureHead) then
			return
		end
		local lists, seen, sig = {}, {}, {}
		for i = 1, #shownMovable do
			local key = shownMovable[i]
			lists[key], seen[key] = {}, {}
			sig[#sig + 1] = "\2" .. key .. "\2" .. T(HEADER_LABEL_KEY[key] or key)
		end
		for i = 1, #flat do
			local entry = flat[i]
			if entry.kind == "row" and entry.row then
				for j = 1, #shownMovable do
					local key = shownMovable[j]
					local text = COLUMN_TEXT[key] and COLUMN_TEXT[key](entry.row) or ""
					if not seen[key][text] then
						seen[key][text] = true
						lists[key][#lists[key] + 1] = text
					end
				end
			end
		end
		for i = 1, #shownMovable do
			local key = shownMovable[i]
			for _, text in ipairs(lists[key]) do
				sig[#sig + 1] = text
			end
		end
		local signature = table.concat(sig, "\1")
		if signature == measuredSig then
			return
		end
		measuredSig = signature
		for i = 1, #shownMovable do
			local key = shownMovable[i]
			measureHead:SetText(T(HEADER_LABEL_KEY[key] or key))
			local w = Theme.MeasureText(measureHead, 0) or 0
			for _, text in ipairs(lists[key]) do
				measureCell:SetText(text)
				w = math.max(w, Theme.MeasureText(measureCell, 0) or 0)
			end
			colW[key] = math.max(COLUMN_MIN_W, math.ceil(w))
		end
	end

	---@return number[]
	local function ScrollSlots()
		MeasureColumns()
		local slots = {}
		for i = 1, #shownMovable do
			slots[i] = (colW[shownMovable[i]] or COLUMN_MIN_W) + COLUMN_GAP
		end
		return slots
	end

	---@return table
	local function ComputeGrid()
		ReadColumns()
		local counts = {}
		for i = 1, #flat do
			if flat[i].kind == "row" and flat[i].row then
				counts[#counts + 1] = GetMaxCrafts(flat[i].row)
			end
		end
		QueueWidths(counts)
		local availW = (viewport:GetWidth() or 0) - GRID_RIGHT - queuePinW
		if availW < RECIPE_MIN_W then
			availW = RECIPE_MIN_W
		end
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
		---@cast viewport table
		viewport._gridFits = plan.fits == true -- read by the tests: the four value columns fit without a horizontal scroll
		gridScrollW = scrollW
		return plan
	end

	---@param b RecipesRow
	local function SetNameRight(b)
		b._name:SetPoint("RIGHT", b, "LEFT", gridFixedW - CELL_GAP, 0)
	end

	---@param b RecipesRow
	LayoutColumns = function(b)
		local GC = Agio.GridColumns
		b._name:SetJustifyH(GC.Justify(GC.AlignOf(GRID_ID, "recipe")))
		for key, fs in pairs(b._cells) do
			fs:SetJustifyH(GC.Justify(GC.AlignOf(GRID_ID, key)))
		end
		b._view:ClearAllPoints()
		b._view:SetPoint("TOPLEFT", b, "TOPLEFT", gridFixedW, 0)
		b._view:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -GRID_RIGHT - queuePinW, 0)
		for _, key in ipairs(shownMovable) do
			local fs = b._cells[key]
			fs:ClearAllPoints()
			fs:SetPoint("LEFT", b._view, "LEFT", GridHScroll.CellX(gridFixedW + gridColX[key], gridFixedW, hOffset), 0)
			fs:SetWidth(colW[key])
		end
	end

	---@param b RecipesRow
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

	local function LayoutHeader()
		local plan = ComputeGrid()
		colRecipe:SetJustifyH(Agio.GridColumns.Justify(Agio.GridColumns.AlignOf(GRID_ID, "recipe")))
		colRecipe:ClearAllPoints()
		colRecipe:SetPoint("LEFT", head, "LEFT", GRID_LEFT + ICON_X, 0)
		colRecipe:SetPoint("RIGHT", head, "LEFT", GRID_LEFT + gridFixedW - CELL_GAP, 0)
		colRecipeHit:ClearAllPoints()
		colRecipeHit:SetAllPoints(colRecipe)

		headView:ClearAllPoints()
		headView:SetPoint("TOPLEFT", head, "TOPLEFT", GRID_LEFT + gridFixedW, 0)
		headView:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", -2 * GRID_RIGHT - queuePinW, 0)
		colQueue:ClearAllPoints()
		colQueue:SetPoint("RIGHT", head, "RIGHT", -2 * GRID_RIGHT, 0)
		colQueue:SetWidth(queuePinW)
		colQueue:SetText(T("queue_col_queue"))
		colQueue:Show()

		for i = 1, #shownMovable do
			local key = shownMovable[i]
			local fs = colHdr[key]
			fs:ClearAllPoints()
			fs:SetPoint("LEFT", headStrip, "LEFT", GridHScroll.CellX(gridFixedW + gridColX[key], gridFixedW, hOffset), 0)
			fs:SetWidth(colW[key])
			fs:SetJustifyH(Agio.GridColumns.Justify(Agio.GridColumns.AlignOf(GRID_ID, key)))
			fs:Show()
			colHit[key]:ClearAllPoints()
			colHit[key]:SetAllPoints(fs)
			colHit[key]:Show()
		end
		for key, fs in pairs(colHdr) do
			if not shownSet[key] then
				fs:Hide()
				colHit[key]:Hide()
			end
		end

		hbar:SetRange(gridScrollW, plan.viewW)
		hbar:SetOffset(hOffset, true)
		hbar:SetShown(not plan.fits)
		if plan.fits then
			hbar:Hide() -- the range update above can show the bar again; it stays hidden when the columns fit
		end
		gridBottom = plan.fits and 1 or (1 + GridHScroll.BAR_H + GRID_BAR_GAP)
		viewport:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -GRID_RIGHT, gridBottom)
	end

	-- Row painting & pooling ---------------------------------------------------
	---@param b RecipesRow
	local function PaintRow(b)
		if b._kind == "row" then
			if b._row and b._row.recipeID == expanded then
				local acc = Theme.Token("acc")
				Theme.Color(b._bg, "fill", acc[1], acc[2], acc[3], 0.18)
			else
				Theme.Stripe(b._bg, (b._idx or 0) % 2 == 0, 0.24, 0.10)
			end
		else
			Theme.Color(b._bg, "fill", 0.08, 0.08, 0.10, 0.45)
		end
	end

	---@param self RecipesQueueInput
	local function SaveInput(self)
		if self._updating or self._escaping then
			return
		end
		local targetID = self._editRecipeID or self._recipeID
		if not targetID or not Agio.CraftQueue then
			return
		end
		local n = math.max(0, math.min(999, math.floor(tonumber(self:GetText()) or 0)))
		self._savedText = tostring(n)
		Agio.CraftQueue.SetCount(targetID, n)
	end

	---@param i number
	---@return RecipesRow
	EnsureRow = function(i)
		local existing = pool[i]
		if existing then
			return existing
		end
		local b = CreateFrame("Button", nil, viewport) --[[@as RecipesRow]]
		b._bg = b:CreateTexture(nil, "BACKGROUND")
		b._bg:SetAllPoints()
		b._arrow = b:CreateTexture(nil, "ARTWORK")
		b._arrow:SetSize(12, 12)
		b._arrow:SetAlpha(0.75)
		b._arrow:SetPoint("LEFT", 6, 0)
		b._iconBox = CreateFrame("Frame", nil, b)
		b._iconBox:SetSize(ICON_SIZE, ICON_SIZE)
		b._icon = b._iconBox:CreateTexture(nil, "ARTWORK")
		b._icon:SetPoint("TOPLEFT", 1, -1)
		b._icon:SetPoint("BOTTOMRIGHT", -1, 1)
		b._icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		Theme.PaintItemIcon(b._iconBox, nil, b._icon)
		b._name = Theme.CreateText(b, "cell")
		b._name:SetJustifyH(Agio.Kit.GetGridTextAlign())
		b._name:SetWordWrap(false)

		b._view = CreateFrame("Frame", nil, b)
		b._view:SetClipsChildren(true)
		local strip = CreateFrame("Frame", nil, b._view)
		strip:SetAllPoints(b._view)
		b._profit = Theme.CreateText(strip, "cell")
		b._profit:SetJustifyH(Agio.Kit.GetGridTextAlign())
		b._mkt = Theme.CreateText(strip, "cell")
		b._mkt:SetJustifyH(Agio.Kit.GetGridTextAlign())
		b._sale = Theme.CreateText(strip, "cell")
		b._sale:SetJustifyH(Agio.Kit.GetGridTextAlign())
		b._cost = Theme.CreateText(strip, "cell")
		b._cost:SetJustifyH(Agio.Kit.GetGridTextAlign())
		b._cells = { cost = b._cost, sale = b._sale, profit = b._profit, mkt = b._mkt }

		local function PaintFav(row)
			if not row._favBtn then
				return
			end
			local isFav = row._row and IsFavorite(row._row.recipeID) or false
			local allowed = row._kind == "row" and not showIgnored
			row._favAllowed = allowed
			row._favOn = allowed and isFav or false
			local paintMark = Theme.Icons and Theme.Icons["PaintFavoriteMark"]
			if type(paintMark) == "function" then
				paintMark(row, row._favOn, 14)
			end
			local over = row.IsMouseOver and row:IsMouseOver() or false
			row._favBtn:SetShown((allowed and (row._favOn or over)) and true or false)
		end
		b._paintFav = PaintFav

		local favBtn = CreateFrame("Button", nil, b)
		b._favBtn = favBtn
		favBtn:SetSize(14, 14)
		favBtn:RegisterForClicks("LeftButtonUp")
		if favBtn.SetFrameLevel and b.GetFrameLevel then
			favBtn:SetFrameLevel((b:GetFrameLevel() or 0) + 3)
		end
		local favBase = favBtn:CreateTexture(nil, "BORDER")
		favBase:SetPoint("CENTER")
		b._favBase = favBase
		local favTex = favBtn:CreateTexture(nil, "ARTWORK")
		favTex:SetPoint("CENTER")
		b._favTex = favTex
		favBtn:SetScript("OnClick", function()
			if b._row then
				ToggleFavorite(b._row.recipeID)
				Render()
			end
		end)
		favBtn:SetScript("OnEnter", function(selfBtn)
			local tipText = b._favOn and T("adv_fav_remove") or T("adv_fav_add")
			if Theme.Tooltip and type(Theme.Tooltip.Show) == "function" then
				Theme.Tooltip.Show(selfBtn, tipText)
			elseif _G.GameTooltip and type(_G.GameTooltip.SetOwner) == "function" then
				_G.GameTooltip:SetOwner(selfBtn, "ANCHOR_TOP")
				_G.GameTooltip:SetText(tipText)
				_G.GameTooltip:Show()
			end
		end)
		favBtn:SetScript("OnLeave", function()
			PaintFav(b)
			if Theme.Tooltip and type(Theme.Tooltip.Hide) == "function" then
				Theme.Tooltip.Hide()
			elseif _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
				_G.GameTooltip:Hide()
			end
		end)
		favBtn:Hide()

		local ignBtn = Agio.Kit.CreateIgnoreButton(b, 16, T("adv_ign_add"), function()
			local r = b._row
			if not r then
				return
			end
			if IsIgnored(r.recipeID) then
				SetIgnored(r.recipeID, false)
				if Agio.Kit and Agio.Kit.Notify then
					Agio.Kit.Notify(T("adv_ign_restored", tostring(r.name or "")), "success")
				end
			else
				SetIgnored(r.recipeID, true)
				ShowUndoToast(r.recipeID, r.name)
			end
			Render()
		end, { iconName = "eyeoff", iconSize = 11, restAlpha = 0.55 }) --[[@as RecipesIgnoreBtn]]
		b._ignBtn = ignBtn
		ignBtn:Hide()

		-- Inline "Search materials (N)" button on expanded recipe total rows.
		local findMatsBtn = Theme.Button.Create(b, {
			variant = "small",
			text = "",
			height = 18,
			onClick = function()
				if b._totalRow and deps.SearchMaterials then
					deps.SearchMaterials(b._totalRow)
				end
			end,
		})
		b._findMatsBtn = findMatsBtn
		findMatsBtn:SetPoint("RIGHT", b, "RIGHT", -GRID_RIGHT, 0)
		findMatsBtn:Hide()

		-- Pinned IN QUEUE controls outside horizontal scroll.
		local qPin = CreateFrame("Frame", nil, b)
		b._qPin = qPin
		qPin:SetWidth(queuePinW)
		qPin:SetPoint("TOPRIGHT", b, "TOPRIGHT", -GRID_RIGHT, 0)
		qPin:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -GRID_RIGHT, 0)
		local qMax = Theme.Button.Create(qPin, {
			variant = "small",
			text = "Max 0",
			width = queueMaxW,
			height = QUEUE_BTN_H,
			onClick = function()
				if not b._row or not Agio.CraftQueue then
					return
				end
				local max = b._maxCrafts or 0
				if max > 0 then
					Agio.CraftQueue.SetCount(b._row.recipeID, max)
					Render()
				end
			end,
		})
		-- Pinned to queueMaxW (widest "Max N" in the list, at least "Max 9"); updated whenever QueueWidths changes.
		qMax._twPinnedWidth = queueMaxW
		qMax:SetWidth(queueMaxW)
		b._qMax = qMax
		qMax:SetPoint("RIGHT", qPin, "RIGHT", 0, 0)
		local qAdd = Agio.Kit.CreateIgnoreButton(qPin, QUEUE_STEP_W, T("queue_add_tip"), function()
			if b._row and Agio.CraftQueue then
				Agio.CraftQueue.Add(b._row.recipeID, 1)
				Render()
			end
		end, { iconName = "plus", iconSize = 10, restAlpha = 0.85 })
		b._qAdd = qAdd
		qAdd:SetPoint("RIGHT", qMax, "LEFT", -QUEUE_GAP, 0)

		local qInput = Theme.Fields.CreateEditBox(qPin, { width = QUEUE_INPUT_W, height = QUEUE_BTN_H, numeric = true, max = 999 }) --[[@as RecipesQueueInput]]
		b._qInput = qInput
		qInput._updating = false
		qInput._escaping = false
		if qInput.SetTextInsets then
			qInput:SetTextInsets(2, 2, 0, 0)
		end
		if qInput.SetJustifyH then
			qInput:SetJustifyH("CENTER")
		end
		qInput:SetPoint("RIGHT", qAdd, "LEFT", -QUEUE_GAP, 0)
		qInput:HookScript("OnEditFocusGained", function(selfInput)
			---@cast selfInput RecipesQueueInput
			selfInput._editRecipeID = selfInput._recipeID
			selfInput._editSaved = selfInput:GetText()
		end)
		qInput:SetScript("OnEnterPressed", function(selfInput)
			---@cast selfInput RecipesQueueInput
			SaveInput(selfInput)
			selfInput._updating = true
			selfInput:ClearFocus()
			selfInput._updating = false
			selfInput._editRecipeID = nil
			selfInput._editSaved = nil
			Render()
		end)
		qInput:HookScript("OnEditFocusLost", function(selfInput)
			---@cast selfInput RecipesQueueInput
			if not selfInput._escaping and not selfInput._updating then
				SaveInput(selfInput)
			end
			selfInput._editRecipeID = nil
			selfInput._editSaved = nil
			selfInput._escaping = false
		end)
		qInput:SetScript("OnEscapePressed", function(selfInput)
			---@cast selfInput RecipesQueueInput
			selfInput._escaping = true
			selfInput._updating = true
			selfInput:SetText(selfInput._editSaved or selfInput._savedText or "0")
			selfInput._updating = false
			selfInput:ClearFocus()
		end)

		local qSub = Agio.Kit.CreateIgnoreButton(qPin, QUEUE_STEP_W, T("queue_remove_tip"), function()
			if b._row and Agio.CraftQueue then
				Agio.CraftQueue.Remove(b._row.recipeID, 1)
				Render()
			end
		end, { iconName = "minus", iconSize = 10, restAlpha = 0.85 })
		b._qSub = qSub
		qSub:SetPoint("RIGHT", qInput, "LEFT", -QUEUE_GAP, 0)

		b:SetScript("OnEnter", function(selfRow)
			if selfRow._kind == "row" then
				local acc = Theme.Token("acc")
				Theme.Color(selfRow._bg, "fill", acc[1], acc[2], acc[3], 0.22)
			end
			if selfRow._paintFav then
				selfRow._paintFav(selfRow)
			end
			local itemID = tonumber(selfRow._itemID)
			-- A recipe row with no crafted item (an enchant) shows its own spell, as the Missing recipes rows do.
			local spellID = selfRow._kind == "row" and selfRow._row and tonumber(selfRow._row.recipeID) or nil
			if ((itemID and itemID > 0) or spellID) and Agio.Kit and type(Agio.Kit.ShowCraftableItemTooltip) == "function" then
				local name = selfRow._row and selfRow._row.name or selfRow._itemName
				local item = (itemID and itemID > 0) and { itemID = itemID, id = itemID, name = name } or { link = "spell:" .. tostring(spellID), name = name }
				-- The craftable count is the Max the row shows (the value the render cached; none on the other lines).
				Agio.Kit.ShowCraftableItemTooltip(selfRow, item, selfRow._kind == "row" and selfRow._maxCrafts or nil)
				local netLine = selfRow._kind == "row" and deps.TooltipNetLine and deps.TooltipNetLine(selfRow._row) or nil
				local tip = _G.GameTooltip
				if netLine and tip and type(tip.AddLine) == "function" then
					tip:AddLine(netLine, 0.85, 0.85, 0.85, true)
					tip:Show()
				end
			end
		end)
		b:SetScript("OnLeave", function(selfRow)
			PaintRow(selfRow)
			if selfRow._paintFav then
				selfRow._paintFav(selfRow)
			end
			if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
				Agio.Kit.HideItemTooltip()
			elseif _G.GameTooltip then
				_G.GameTooltip:Hide()
			end
		end)
		pool[i] = b
		return b
	end

	-- Filtering & Flattening ---------------------------------------------------
	---@param r table
	---@return boolean
	local function PassesPresets(r)
		local presets = deps.GetPresets and deps.GetPresets() or {}
		if presets.rent and not (r.complete and r.profit > 0) then
			return false
		end
		if presets.bags and GetMaxCrafts(r) <= 0 then
			return false
		end
		if presets.fav and not IsFavorite(r.recipeID) then
			return false
		end
		return not presets.sell or (r.perDay ~= nil and r.perDay >= SELL_PER_DAY_MIN)
	end

	---@return boolean
	local function FiltersActive()
		local query = deps.GetSearchQuery and deps.GetSearchQuery() or ""
		local presets = deps.GetPresets and deps.GetPresets() or {}
		return query ~= "" or presets.rent or presets.bags or presets.fav or presets.sell or showIgnored
	end

	local function Flatten()
		flat = {}
		visibleRecipes = 0
		local rows = deps.GetRows and deps.GetRows() or {}
		local query = deps.GetSearchQuery and deps.GetSearchQuery() or ""
		local matcher = Agio.ItemMatch
		local useWide = matcher.ParseWide ~= nil and matcher.MatchesWide ~= nil
		local parts = useWide and matcher.ParseWide(query) or matcher.Parse(query)
		local favs, rest = {}, {}
		local function RunPass(allowFuzzy)
			for i = 1, #rows do
				local r = rows[i]
				local ign = IsIgnored(r.recipeID)
				local keep = showIgnored and ign or (not showIgnored and not ign)
				local matchOk
				if useWide then
					matchOk = matcher.MatchesWide(r.name, parts, allowFuzzy)
				else
					matchOk = matcher.Matches(r.name, parts)
				end
				if keep and matchOk and PassesPresets(r) then
					if not showIgnored and IsFavorite(r.recipeID) then
						favs[#favs + 1] = r
					else
						rest[#rest + 1] = r
					end
				end
			end
		end
		RunPass(false)
		if #favs == 0 and #rest == 0 and useWide and parts.hasFuzzy then
			RunPass(true)
		end
		local function Append(r)
			visibleRecipes = visibleRecipes + 1
			flat[#flat + 1] = { kind = "row", row = r }
			if expanded == r.recipeID then
				for j = 1, #r.lines do
					flat[#flat + 1] = { kind = "line", line = r.lines[j] }
				end
				flat[#flat + 1] = { kind = "total", row = r }
			end
		end
		for i = 1, #favs do
			Append(favs[i])
		end
		for i = 1, #rest do
			Append(rest[i])
		end
	end

	-- Hidden text probes for reagent and wrapped recipe name heights: created on the first draw.
	local lineMeasure, wrapMeasure = nil, nil
	Render = function()
		if not frame then
			return
		end
		Flatten()
		LayoutHeader()
		local viewH = (box:GetHeight() or 0) - 1 - gridBottom
		if viewH < ROW_H then
			viewH = Theme.Window.SIZES.advisor.def[2] - 130
		end
		local total = #flat
		-- Each row's height: a reagent line whose name does not fit its room takes two lines (measured once per draw).
		if not lineMeasure then
			local holder = CreateFrame("Frame", nil, box)
			holder:SetSize(1, 1)
			holder:SetPoint("TOPLEFT", box, "TOPLEFT", 0, 0)
			holder:SetAlpha(0)
			lineMeasure = Theme.CreateText(holder, "cell")
			lineMeasure:SetWordWrap(false)
			lineMeasure:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
			wrapMeasure = Theme.CreateText(holder, "cell")
			wrapMeasure:SetWordWrap(true)
			wrapMeasure:SetPoint("TOPLEFT", holder, "TOPLEFT", 0, 0)
		end
		---@cast wrapMeasure -nil
		local heights = {}
		for i = 1, total do
			local entry = flat[i]
			heights[i] = ROW_H
			if entry.kind == "line" then
				local l = entry.line
				local room = (gridFixedW - CELL_GAP) - (28 + (l.depth or 0) * 14 + 22)
				lineMeasure:SetText(string.format("%s x%d", tostring(l.name or ""), l.qty or 1))
				heights[i] = (Theme.MeasureText(lineMeasure, 0) or 0) > room and LINE_H2 or LINE_H
			elseif entry.kind == "row" and entry.row then
				local room = math.max(1, (gridFixedW - CELL_GAP - 18) - (ICON_X + ICON_SIZE + ICON_NAME_GAP))
				local name = tostring(entry.row.name or "")
				local oneLineW = nameWidthCache[name]
				if oneLineW == nil then
					lineMeasure:SetText(name)
					oneLineW = Theme.MeasureText(lineMeasure, 0) or 0
					nameWidthCache[name] = oneLineW
				end
				if oneLineW <= room then
					heights[i] = ROW_H
				else
					local wKey = name .. "\0" .. tostring(math.floor(room))
					local cachedH = wrapHeightCache[wKey]
					if cachedH ~= nil then
						heights[i] = cachedH
					else
						wrapMeasure:SetWidth(room)
						wrapMeasure:SetText(name)
						local realH = wrapMeasure.GetStringHeight and wrapMeasure:GetStringHeight() or nil
						if type(realH) == "number" and realH > 0 then
							cachedH = math.max(ROW_H, math.ceil(realH) + 8)
						else
							local lines = math.max(1, math.ceil(oneLineW / (room * 0.92)))
							cachedH = lines == 1 and ROW_H or (12 + 14 * lines)
						end
						wrapHeightCache[wKey] = cachedH
						heights[i] = cachedH
					end
				end
			end
		end
		lastHeights = heights
		-- The last offset that still fills the list: the rows above it are scrolled off.
		local maxOff, used = total, 0
		while maxOff > 0 and used + heights[maxOff] <= viewH do
			used = used + heights[maxOff]
			maxOff = maxOff - 1
		end
		offset = math.max(0, math.min(offset, maxOff))
		-- The rows that fit from the first one shown.
		local visible, acc = 0, 0
		for i = offset + 1, total do
			if visible > 0 and acc + heights[i] > viewH then
				break
			end
			acc = acc + heights[i]
			visible = visible + 1
		end
		lastLayoutW = math.floor((viewport:GetWidth() or 0) + 0.5)
		lastLayoutVis = visible
		if scroll then
			scroll:SetRange(total, math.max(1, visible))
			scroll:SetOffset(offset, true)
		end
		local rows = deps.GetRows and deps.GetRows() or {}
		local buildDone, buildTotal = 0, 0
		if deps.GetBuildCounts then
			buildDone, buildTotal = deps.GetBuildCounts()
		end
		local showEmpty = total == 0 and buildDone >= buildTotal
		empty:SetShown(showEmpty)
		if showEmpty then
			if showIgnored then
				empty:SetText(T("adv_ignored_empty"))
			elseif #rows > 0 and FiltersActive() then
				empty:SetText(T("adv_no_matches"))
			else
				empty:SetText(T("adv_empty"))
			end
		end

		local queueByID = {}
		if Agio.CraftQueue and type(Agio.CraftQueue.GetQueue) == "function" then
			for _, qEntry in ipairs(Agio.CraftQueue.GetQueue()) do
				local rid = tonumber(qEntry and qEntry.recipeID)
				if rid then
					queueByID[rid] = tonumber(qEntry.count) or 0
				end
			end
		end

		local y = 0
		for slot = 1, visible do
			local entry = flat[offset + slot]
			local b = pool[slot] or EnsureRow(slot)
			if not entry then
				b:Hide()
			else
				local h = heights[offset + slot] or ROW_H
				b:SetHeight(h)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + h
				b._kind = entry.kind
				b._idx = offset + slot
				LayoutColumns(b)
				if entry.kind == "row" then
					local r = entry.row
					b._row = r
					b._totalRow = nil
					b._itemID = tonumber(r.outputItemID)
					b._maxCrafts = nil
					b._itemName = nil
					if b._findMatsBtn then
						b._findMatsBtn:Hide()
					end
					if Theme.Icons then
						Theme.Icons.Bind(b._arrow, expanded == r.recipeID and "minus" or "plus", "muted")
					end
					b._arrow:Show()
					local quality = Agio.ItemInfo and type(Agio.ItemInfo.Quality) == "function" and Agio.ItemInfo.Quality(r.outputItemID) or nil
					b._iconBox:SetSize(ICON_SIZE, ICON_SIZE)
					b._iconBox:ClearAllPoints()
					b._iconBox:SetPoint("LEFT", ICON_X, 0)
					Theme.PaintItemIcon(b._iconBox, quality)
					b._icon:SetTexture(deps.ItemIcon(r.outputItemID, r.icon))
					b._iconBox:Show()
					b._name:ClearAllPoints()
					b._name:SetPoint("LEFT", b._iconBox, "RIGHT", ICON_NAME_GAP, 0)
					b._name:SetPoint("RIGHT", b, "LEFT", gridFixedW - CELL_GAP - 18, 0)
					-- The whole name: wrapped by words onto as many lines as it needs inside the row height, never cut.
					b._name:SetText(r.name or "")
					b._name:SetWordWrap(h > ROW_H)
					b._name:SetMaxLines(0)
					if quality and Theme.QualityColor then
						b._name:SetTextColor(Theme.QualityColor(quality))
					else
						local tc = Theme.Token("text")
						Theme.SetTextColor(b._name, tc[1], tc[2], tc[3], tc[4])
					end
					if b._favBtn then
						b._favBtn:ClearAllPoints()
						b._favBtn:SetPoint("TOPLEFT", b._iconBox, "TOPLEFT", -3, 3)
					end
					if b._paintFav then
						b._paintFav(b)
					end
					if b._ignBtn then
						b._ignBtn:ClearAllPoints()
						b._ignBtn:SetPoint("RIGHT", b, "LEFT", gridFixedW - 2, 0)
						b._ignBtn:Show()
						local isIgn = IsIgnored(r.recipeID)
						b._ignBtn._tooltip = isIgn and T("adv_ign_remove") or T("adv_ign_add")
						if b._ignBtn._icon and Theme.Icons then
							Theme.Icons.Bind(b._ignBtn._icon, isIgn and "refresh" or "eyeoff", isIgn and "good" or "muted")
						end
					end
					if b._qPin then
						b._qPin:Show()
					end
					local qCount = queueByID[r.recipeID] or 0
					local maxCrafts = GetMaxCrafts(r)
					b._maxCrafts = maxCrafts
					local qInput = b._qInput
					if qInput then
						qInput._recipeID = r.recipeID
						qInput._savedText = tostring(qCount)
						local focused = type(qInput.HasFocus) == "function" and qInput:HasFocus()
						if not focused and qInput.SetText then
							qInput._updating = true
							qInput:SetText(tostring(qCount))
							qInput._updating = false
						end
					end
					if b._qSub then
						b._qSub:SetAlpha(qCount > 0 and 0.9 or 0.35)
						if b._qSub.SetEnabled then
							b._qSub:SetEnabled(qCount > 0)
						end
					end
					if b._qMax then
						b._qMax:SetText(T("adv_max_btn", maxCrafts))
						-- The button and the queue cell follow the widest Max of the list (see QueueWidths).
						b._qMax._twPinnedWidth = queueMaxW
						b._qMax:SetWidth(queueMaxW)
						b._qPin:SetWidth(queuePinW)
						local enabled = maxCrafts > 0
						b._qMax:SetAlpha(enabled and 1 or 0.38)
						if b._qMax.SetEnabled then
							b._qMax:SetEnabled(enabled)
						end
						Theme.Paint(b._qMax, "badge.acc", { outline = true })
						if b._qMax._label then
							Theme.Text.Apply(b._qMax._label, QUEUE_BTN_FONT, enabled and "acc" or "muted")
						end
					end
					ValueCell(b._cost, r.cost > 0 and Agio.Money.FormatCompact(r.cost) or "—")
					ValueCell(b._sale, r.sale > 0 and Agio.Money.FormatCompact(r.sale) or "—")
					ValueCell(b._profit, ProfitText(r))
					ValueCell(b._mkt, MarketPctText(r))
					ShowCells(b, CELLS_ROW)
					b:SetScript("OnClick", function()
						local model = deps.Model and deps.Model()
						expanded = model and model.ToggleExpanded(expanded, r.recipeID) or nil
						Render()
					end)
				elseif entry.kind == "line" then
					local l = entry.line
					b._row = nil
					b._totalRow = nil
					b._itemID = tonumber(l.itemID)
					b._maxCrafts = nil
					b._itemName = l.name
					if b._favBtn then
						b._favBtn:Hide()
					end
					if b._ignBtn then
						b._ignBtn:Hide()
					end
					if b._qPin then
						b._qPin:Hide()
					end
					if b._findMatsBtn then
						b._findMatsBtn:Hide()
					end
					b._arrow:Hide()
					local lQuality = Agio.ItemInfo and type(Agio.ItemInfo.Quality) == "function" and Agio.ItemInfo.Quality(l.itemID) or nil
					b._iconBox:SetSize(16, 16)
					b._iconBox:ClearAllPoints()
					b._iconBox:SetPoint("LEFT", 28 + (l.depth or 0) * 14, 0)
					Theme.PaintItemIcon(b._iconBox, lQuality)
					b._icon:SetTexture(deps.ItemIcon(l.itemID))
					b._iconBox:Show()
					b._name:ClearAllPoints()
					b._name:SetPoint("LEFT", b._iconBox, "RIGHT", 6, 0)
					SetNameRight(b)
					-- The name is the whole text: it wraps to a second line when it does not fit, and is never cut.
					b._name:SetText(string.format("%s x%d", tostring(l.name or ""), l.qty or 1))
					b._name:SetWordWrap(true)
					b._name:SetMaxLines(2)
					if lQuality and Theme.QualityColor then
						b._name:SetTextColor(Theme.QualityColor(lQuality))
					else
						local tc = Theme.Token("text")
						Theme.SetTextColor(b._name, tc[1], tc[2], tc[3], tc[4])
					end
					ValueCell(b._cost, l.cost > 0 and Agio.Money.FormatCompact(l.cost) or "—")
					local saleKey = SOURCE_KEY[l.source] or "src_ah"
					Theme.Text.SetComposed(b._sale, function()
						return "|cffDCA77F" .. T(saleKey) .. "|r"
					end)
					b._profit:SetText("")
					b._mkt:SetText("")
					ShowCells(b, CELLS_LINE)
					b:SetScript("OnClick", nil)
				else
					local r = entry.row
					b._row = nil
					b._totalRow = r
					b._itemID = nil
					b._maxCrafts = nil
					b._itemName = nil
					if b._favBtn then
						b._favBtn:Hide()
					end
					if b._ignBtn then
						b._ignBtn:Hide()
					end
					if b._qPin then
						b._qPin:Hide()
					end
					b._arrow:Hide()
					b._iconBox:Hide()
					local summaryText
					if r.complete then
						local net = tonumber(r.sale) or 0
						if r.saleChannel == "auction" and Agio.Money and Agio.Money.NetAfterCut then
							net = Agio.Money.NetAfterCut(net, deps.AdvisorCut())
						end
						summaryText = T("adv_total", Agio.Money.FormatCompact(r.cost or 0), Agio.Money.FormatCompact(net), ProfitText(r))
					else
						summaryText = T("adv_nosale")
					end
					local ahCount = RecipesTable.AHMaterialCount(r)
					b._name:ClearAllPoints()
					b._name:SetPoint("LEFT", 28, 0)
					if ahCount > 0 and b._findMatsBtn then
						b._findMatsBtn:SetText(T("adv_search_mats_count_btn", ahCount))
						b._findMatsBtn:Show()
						b._name:SetPoint("RIGHT", b._findMatsBtn, "LEFT", -8, 0)
					else
						if b._findMatsBtn then
							b._findMatsBtn:Hide()
						end
						b._name:SetPoint("RIGHT", b, "RIGHT", -6, 0)
					end
					FitCell(b._name, summaryText)
					ShowCells(b, CELLS_NONE)
					b:SetScript("OnClick", nil)
				end
				PaintRow(b)
				b:Show()
			end
		end
		for i = visible + 1, #pool do
			pool[i]:Hide()
		end

		if deps.OnRendered then
			deps.OnRendered(visibleRecipes)
		end
	end

	local function ApplyLabels()
		colRecipe:SetText(T("adv_col_recipe"))
		for key, fs in pairs(colHdr) do
			fs:SetText(T(HEADER_LABEL_KEY[key] or key))
		end
		if undoToast:IsShown() and undoName then
			undoToast.text:SetText(T("adv_ign_toast", undoName))
			undoBtn:SetText(T("adv_undo"))
		end
		local rows = deps.GetRows and deps.GetRows() or {}
		if showIgnored then
			empty:SetText(T("adv_ignored_empty"))
		elseif #rows > 0 and FiltersActive() then
			empty:SetText(T("adv_no_matches"))
		else
			empty:SetText(T("adv_empty"))
		end
	end

	local function PaintRows()
		for i = 1, #pool do
			if pool[i]._kind then
				PaintRow(pool[i])
			end
		end
	end

	local function RestoreAllIgnored()
		WriteIdMap(IGN_KEY, {})
		showIgnored = false
		ClearUndoToast()
		Agio.Log("info", "prof.advisor", "recipe.restore_all", "All ignored recipes restored")
	end

	return {
		Render = Render,
		LayoutHeader = LayoutHeader,
		PaintRows = PaintRows,
		ApplyLabels = ApplyLabels,
		InvalidateMaxCrafts = InvalidateMaxCrafts,
		ClearUndoToast = ClearUndoToast,
		FiltersActive = FiltersActive,
		IgnoredCount = IgnoredCount,
		RestoreAllIgnored = RestoreAllIgnored,
		IsShowingIgnored = function() return showIgnored end,
		SetShowingIgnored = function(v) showIgnored = v == true end,
		GetVisibleCount = function() return visibleRecipes end,
		ResetScroll = function() offset = 0 end,
		ClearExpanded = function() expanded = nil end,
		ForgetSession = function()
			showIgnored = false
			expanded = nil
			offset = 0
			visibleRecipes = 0
			ClearUndoToast()
			InvalidateMaxCrafts()
		end,
		tourParts = {
			head = head,
			rows = box,
			queueCol = colQueue,
		},
	}
end

return RecipesTable
