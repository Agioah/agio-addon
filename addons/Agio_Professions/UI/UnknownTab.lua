local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- Missing recipes tab ("Recetas que faltan" / "Missing recipes") of the Professions window (the prototype's table): the recipes the character does not
-- know, a search, a Filtros button for the source (all, the Auction House, or a vendor or a representative), one row per
-- recipe with its recipe icon, skill, source, the recipe's price and the search of the recipe, and the side panel. The icon
-- shows the crafted item's tooltip, or the recipe's own spell tooltip when nothing is crafted (enchants).
-- Every column fits the list's width: no horizontal scroll. The recipe name takes the rest and is cut with an ellipsis; the
-- source is cut before the price; the skill and the price keep their measured width; the row action goes first when the
-- name would be too narrow (the side panel keeps its search button).
-- The list is built in slices (AdvisorModel.StartUnknownBuild): while it loads, the list shows the loading text, and
-- selecting another section or closing the window cancels it.
local UnknownTab = {}
Agio.UI.ProfUnknownTab = UnknownTab
Agio.UI.ProfMissingTab = UnknownTab

local ROW_H = 24
local SEARCH_ROW_H = 26
local CELL_GAP = 6
-- Space kept on each side of a measured cell's text.
local CELL_PAD = 4
local SOURCE_MAX_W = 150
local SOURCE_MIN_W = 48
local NAME_MIN_W = 96
local ACTION_MIN_W = 76
local ACTION_INSET = 6
-- The button's own padding around its label.
local ACTION_PAD = 16
-- The recipe icon sits at the left of the list; the name starts after it.
local ICON_W, ICON_GAP = 18, 6
local LIST_PAD = 8
local NAME_X = LIST_PAD + ICON_W + ICON_GAP
-- The list box keeps 1 px on the left and the vertical bar's gutter on the right.
local VIEW_LEFT, VIEW_RIGHT = 1, 8
local WHEEL_ROWS = 3
-- 12345 gold, 67 silver, 89 copper: the widest price the price cell is measured for.
local PRICE_SAMPLE = 123456789
local LOG = "prof.advisor"

local function T(key, ...)
	if Agio.Strings and type(Agio.Strings.T) == "function" then
		return Agio.Strings.T("prof", key, ...)
	end
	return key
end

local function FormatMoney(copper, signed)
	if type(copper) ~= "number" then
		return "—"
	end
	if Agio.Money and type(Agio.Money.Format) == "function" then
		if signed and copper > 0 then
			return "+" .. Agio.Money.Format(copper)
		end
		return Agio.Money.Format(copper)
	end
	return tostring(copper)
end

local FitCell = Agio.Theme.FitCell

--- Paints a text in one of the theme's tokens (the accent of a tradeable recipe, the muted colour of the rest).
---@param fs FontString
---@param token string
local function PaintText(fs, token)
	local c = Agio.Theme.Token(token)
	Agio.Theme.SetTextColor(fs, c[1], c[2], c[3], c[4])
end

--- Sets a cell's left edge (measured from the row's left edge) and width.
---@param obj Frame|FontString
---@param frame Frame the row or the header line the cell sits in
---@param x number
---@param w number
local function PlaceAt(obj, frame, x, w)
	obj:ClearAllPoints()
	obj:SetPoint("LEFT", frame, "LEFT", x, 0)
	obj:SetWidth(math.max(0, w))
end

--- Plans the cells of a line for the width the list has. The icon and the name come first, then the skill, the source, the
--- price and the row action. The name takes the rest; the source gives up its width before the price does; the action is
--- dropped when the name would be narrower than NAME_MIN_W.
---@param availW number width of the header and of the rows
---@param m table { skillW, priceW, actionW, sourceW } the widths the cells keep (text plus CELL_PAD on each side)
---@return table plan { showAction, nameX, nameW, skillX, skillW, sourceX, sourceW, priceX, priceW, actionX, actionW }
local function PlanColumns(availW, m)
	local skillW, priceW, actionW = m.skillW, m.priceW, m.actionW
	local right = math.max(0, availW - CELL_GAP)
	-- The name's width when the cells after it take srcW for the source, and the action is shown or not.
	local function nameFor(srcW, showAction)
		local used = skillW + srcW + priceW
		local gaps = 3 -- name|skill, skill|source, source|price
		if showAction then
			used = used + actionW
			gaps = gaps + 1 -- price|action
		end
		return right - NAME_X - used - gaps * CELL_GAP
	end
	local showAction, srcW = true, m.sourceW
	local nameW = nameFor(srcW, true)
	if nameW < NAME_MIN_W then
		showAction = false
		nameW = nameFor(srcW, false)
	end
	if nameW < NAME_MIN_W and srcW > SOURCE_MIN_W then
		srcW = math.max(SOURCE_MIN_W, srcW - (NAME_MIN_W - nameW))
		nameW = nameFor(srcW, showAction)
	end
	if nameW < 0 then
		srcW = math.max(0, srcW + nameW)
		nameW = nameFor(srcW, showAction)
	end
	nameW = math.max(0, nameW)
	local plan = {
		showAction = showAction,
		nameX = NAME_X,
		nameW = nameW,
		skillW = skillW,
		sourceW = srcW,
		priceW = priceW,
		actionW = actionW,
	}
	plan.skillX = NAME_X + nameW + CELL_GAP
	plan.sourceX = plan.skillX + skillW + CELL_GAP
	plan.priceX = plan.sourceX + srcW + CELL_GAP
	plan.actionX = plan.priceX + priceW + CELL_GAP
	return plan
end

-- Exported for the tests: the cell plan is a pure function of the widths.
UnknownTab.PlanColumns = PlanColumns

--- The item descriptor of the tooltip: the crafted item, or the recipe's own spell (its hyperlink, else "spell:<id>").
---@param row table a row of the model
---@return table descriptor for Agio.Kit.ShowItemTooltip
local function TooltipOf(row)
	if row.craftedItemID and row.craftedItemID > 0 then
		return { itemID = row.craftedItemID }
	end
	return { link = row.hyperlink or ("spell:" .. tostring(row.recipeID)) }
end

--- Shows the game tooltip of a row's icon (on hover only: nothing is requested while the list is drawn).
---@param owner Frame the icon
---@param row table|nil
local function ShowIconTip(owner, row)
	if row and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
		Agio.Kit.ShowItemTooltip(owner, TooltipOf(row))
	end
end

local function HideIconTip()
	if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
		Agio.Kit.HideItemTooltip()
	end
end

--- A recipe icon button: the texture, the mouse for the tooltip and the wheel (the row keeps its click).
---@class AgioUnknownRecipeIcon: Button
---@field _tex Texture the recipe icon
---@field _iconID number|nil the file id the texture shows

---@param parent Frame
---@return AgioUnknownRecipeIcon
local function NewIcon(parent)
	local icon = CreateFrame("Button", nil, parent)
	---@cast icon AgioUnknownRecipeIcon
	icon:SetSize(ICON_W, ICON_W)
	icon._tex = icon:CreateTexture(nil, "ARTWORK")
	icon._tex:SetAllPoints()
	icon:EnableMouse(true)
	icon:EnableMouseWheel(true)
	return icon
end

---@param button AgioUnknownRecipeIcon
---@param row table|nil
local function SetRowIcon(button, row)
	local icon = row and row.icon or nil
	button:SetShown(icon ~= nil)
	if icon ~= nil and button._iconID ~= icon then
		button._tex:SetTexture(icon)
		button._iconID = icon
	end
end

---@param host table
---@param asideHost table|nil
---@param ctx table
---@return table tab
function UnknownTab.Create(host, asideHost, ctx)
	local Theme = Agio.Theme
	local Model = Agio.MODULES and Agio.MODULES.AdvisorModel

	local state = {
		query = "",
		sourceFilter = "all",
		allRows = {},
		filtered = {},
		selectedID = nil,
		selected = nil,
		loading = false,
		-- The widths of the cells for the list shown; measured once per list (MeasureList), never per draw.
		widths = nil,
	}
	local offset = 0 -- the first row of the list shown (in rows)
	local layout = PlanColumns(0, { skillW = 0, priceW = 0, actionW = 0, sourceW = 0 })
	local pool = {} -- the list's row buttons, by slot
	local scroll = nil
	local Render -- draws the list; set below, once the side panel exists
	local ScrollBy -- the wheel over the list or over a row icon; set below, once the list box exists
	local ApplyFilter -- filters the rows and measures the list again; set below
	local job = nil -- the build of the list in progress (AdvisorModel.StartUnknownBuild), nil when none
	local jobToken = 0 -- a slice runs only while its token is the current one

	-- Texts that are never seen (their frame is transparent): they measure the width of a text in the cell or the header font.
	local measureHolder = CreateFrame("Frame", nil, host)
	measureHolder:SetSize(1, 1)
	measureHolder:SetPoint("TOPLEFT", host, "TOPLEFT", 0, 0)
	measureHolder:SetAlpha(0)
	local measureCell = Theme.CreateText(measureHolder, "cell")
	measureCell:SetWordWrap(false)
	measureCell:SetPoint("TOPLEFT", measureHolder, "TOPLEFT", 0, 0)
	local measureHead = Theme.CreateText(measureHolder, "colhead")
	measureHead:SetWordWrap(false)
	measureHead:SetPoint("TOPLEFT", measureHolder, "TOPLEFT", 0, 0)

	---@param fs FontString
	---@param text string
	---@return number width in pixels
	local function Measure(fs, text)
		fs:SetText(text)
		return Theme.MeasureText(fs, 0)
	end

	--- The widths the cells keep for a list: the skill and the action keep their own; the source and the price take the widest
	--- text of the list (the source up to SOURCE_MAX_W). Called once per list (a new list, a filter change), never per draw.
	---@param list table[] the rows the list shows
	local function MeasureList(list)
		local longestSource = Measure(measureHead, T("unk_col_source"))
		local longestPrice = Measure(measureHead, T("unk_col_price"))
		for i = 1, #list do
			longestSource = math.max(longestSource, Measure(measureCell, list[i].source or "—"))
			longestPrice = math.max(longestPrice, Measure(measureCell, FormatMoney(list[i].recipePrice, false)))
		end
		state.widths = {
			skillW = math.max(Measure(measureHead, T("unk_col_skill")), Measure(measureCell, "999")) + 2 * CELL_PAD,
			priceW = math.max(longestPrice, Measure(measureCell, FormatMoney(PRICE_SAMPLE, false))) + 2 * CELL_PAD,
			actionW = math.max(ACTION_MIN_W, Measure(measureCell, T("unk_btn_search")) + 2 * ACTION_INSET + ACTION_PAD),
			sourceW = math.min(SOURCE_MAX_W, longestSource + 2 * CELL_PAD),
		}
	end
	MeasureList({})

	--- True when the Auction House is open (the only place a search can be sent).
	---@return boolean
	local function AHOpen()
		local gate = Agio.AH and Agio.AH.Gate
		return gate ~= nil and type(gate.IsAHOpen) == "function" and gate.IsAHOpen() == true
	end

	---@param key string
	---@param kind string|nil
	local function Notify(key, kind)
		if Agio.Kit and Agio.Kit.Notify then
			Agio.Kit.Notify(T(key), kind or "info")
		end
	end

	--- The item's own name, for the search (the item's name, not the recipe's).
	---@param itemID number
	---@return string
	local function ItemName(itemID)
		local names = Agio.MODULES and Agio.MODULES.HubNames
		if names and type(names.Name) == "function" then
			return names.Name(itemID)
		end
		return "i:" .. tostring(itemID)
	end

	--- Searches one recipe: its teaching item, by the item id, on the Auction House. The window says why it cannot.
	---@param r table|nil a row of the model
	local function SearchRecipe(r)
		local itemID = r and r.tradeable == true and tonumber(r.recipeItemID) or nil
		if not itemID or itemID <= 0 then
			return
		end
		if not AHOpen() then
			Notify("unk_ah_closed")
			return
		end
		if ctx and type(ctx.SearchItem) == "function" then
			ctx.SearchItem(itemID, ItemName(itemID), 1)
		end
	end

	-- The top of the section: the prototype's "Buscar todas en subasta" sits on its own line at the right, above the search row.
	local topRow = CreateFrame("Frame", nil, host)
	topRow:SetHeight(22)
	topRow:SetPoint("TOPLEFT", host, "TOPLEFT", 8, -8)
	topRow:SetPoint("TOPRIGHT", host, "TOPRIGHT", -8, -8)

	local searchAllBtn = Theme.CreateButton(topRow, { text = T("unk_search_all_ah"), variant = "primary", width = 150, height = 22 })
	searchAllBtn:SetScript("OnClick", function()
		local reagents, seen = {}, {}
		for i = 1, #state.filtered do
			local r = state.filtered[i]
			local itemID = r.tradeable == true and tonumber(r.recipeItemID) or nil
			if itemID and itemID > 0 and not seen[itemID] then
				seen[itemID] = true
				reagents[#reagents + 1] = {
					itemID = itemID,
					itemKey = "i:" .. tostring(itemID),
					name = ItemName(itemID),
					qty = 1,
				}
			end
		end
		if #reagents == 0 then
			Notify("unk_no_tradeable")
			return
		end
		if not AHOpen() then
			Notify("unk_ah_closed")
			return
		end
		if Agio.Events and type(Agio.Events.Emit) == "function" then
			Agio.Events.Emit("PROFESSION_REAGENTS_SEARCH", {
				recipeID = 0,
				name = T("tab_unknown"),
				reagents = reagents,
			})
		end
	end)
	searchAllBtn:SetPoint("RIGHT", topRow, "RIGHT", 0, 0)

	-- The search row: the search box takes the width the Filtros button leaves (the prototype's grow search).
	local bar = CreateFrame("Frame", nil, host)
	bar:SetHeight(SEARCH_ROW_H)
	bar:SetPoint("TOPLEFT", topRow, "BOTTOMLEFT", 0, -6)
	bar:SetPoint("TOPRIGHT", topRow, "BOTTOMRIGHT", 0, -6)

	-- The Filtros button: its one group is the source (Todas, En subasta, Vendedor / Rep), the same session state as before.
	local filters = ctx.Filters.Track(Theme.Choice.CreateFilterButton(bar, {
		text = function() return T("adv_filters") end,
		groups = {
			ctx.Filters.Single("source", ctx.Filters.UNKNOWN_SOURCE, function() return state.sourceFilter end, function(id)
				state.sourceFilter = id or "all"
				ApplyFilter()
			end, "all"),
		},
		height = SEARCH_ROW_H,
	}))
	filters:SetPoint("RIGHT", bar, "RIGHT", 0, 0)

	local searchBox = Theme.Fields.CreateSearchBox(bar, {
		height = SEARCH_ROW_H,
		placeholder = T("unk_search_placeholder"),
		onChange = function(text)
			state.query = text or ""
			ApplyFilter()
		end,
	})
	searchBox:SetPoint("LEFT", bar, "LEFT", 0, 0)
	searchBox:SetPoint("RIGHT", filters, "LEFT", -8, 0)

	local emptyText = Theme.CreateText(host, "dim", 11)
	emptyText:SetPoint("CENTER", host, "CENTER", 0, -10)
	emptyText:SetText(T("unk_no_prof"))
	emptyText:Hide()

	-- Aside panel
	local asideTitle, asideSub, asideSource, asidePrice, asideBtn, asideNote, asideIcon
	if asideHost then
		asideIcon = NewIcon(asideHost)
		asideIcon:SetSize(28, 28)
		asideIcon:SetPoint("TOPLEFT", asideHost, "TOPLEFT", 10, -10)
		asideIcon:SetScript("OnEnter", function(self) ShowIconTip(self, state.selected) end)
		asideIcon:SetScript("OnLeave", HideIconTip)
		asideIcon:SetScript("OnMouseWheel", function(_, delta) ScrollBy(delta) end)
		asideIcon:Hide()

		-- The title and the lines under it start at the same left edge, right of the recipe's icon.
		asideTitle = Theme.CreateText(asideHost, "header", 13)
		asideTitle:SetJustifyH("LEFT")
		asideTitle:SetWordWrap(false)
		asideTitle:SetPoint("TOPLEFT", asideIcon, "TOPRIGHT", 8, 0)
		asideTitle:SetPoint("TOPRIGHT", asideHost, "TOPRIGHT", -10, -10)

		asideSub = Theme.CreateText(asideHost, "dim", 10)
		asideSub:SetPoint("TOPLEFT", asideTitle, "BOTTOMLEFT", 0, -4)

		asideSource = Theme.CreateText(asideHost, "text", 11)
		asideSource:SetPoint("TOPLEFT", asideSub, "BOTTOMLEFT", 0, -14)

		asidePrice = Theme.CreateText(asideHost, "text", 11)
		asidePrice:SetPoint("TOPLEFT", asideSource, "BOTTOMLEFT", 0, -6)

		asideBtn = Theme.CreateButton(asideHost, { text = T("unk_btn_search_one"), variant = "primary", width = 180, height = 24 })
		asideBtn:SetScript("OnClick", function()
			SearchRecipe(state.selected)
		end)
		asideBtn:SetPoint("TOPLEFT", asidePrice, "BOTTOMLEFT", 0, -14)
		asideBtn:Hide()

		asideNote = Theme.CreateText(asideHost, "dim", 10)
		asideNote:SetPoint("TOPLEFT", asidePrice, "BOTTOMLEFT", 0, -14)
		asideNote:SetPoint("TOPRIGHT", asideHost, "TOPRIGHT", -10, -14)
		asideNote:Hide()
	end

	local function UpdateAside()
		if not asideHost then
			return
		end
		local r = state.selected
		if not r then
			asideTitle:SetText(T("tab_unknown"))
			asideSub:SetText("")
			asideSource:SetText("")
			asidePrice:SetText("")
			asideIcon:Hide()
			asideBtn:Hide()
			asideNote:Hide()
			return
		end
		FitCell(asideTitle, r.name or "")
		SetRowIcon(asideIcon, r)
		Theme.Text.SetComposed(asideSub, function()
			return string.format("%s %d", T("unk_col_skill"), r.skill or 0)
		end)
		Theme.Text.SetComposed(asideSource, function()
			return string.format("%s: %s", T("unk_col_source"), r.source or "—")
		end)
		Theme.Text.SetComposed(asidePrice, function()
			return string.format("%s: %s", T("unk_col_price"),
				r.tradeable and FormatMoney(r.recipePrice, false) or T("unk_not_tradeable"))
		end)
		if r.tradeable and r.recipeItemID and r.recipeItemID > 0 then
			asideBtn:Show()
			asideNote:Hide()
		else
			asideBtn:Hide()
			Theme.Text.SetComposed(asideNote, function()
				return string.format(T("unk_source_note"), r.source or "—")
			end)
			asideNote:Show()
		end
	end

	--- Selects a recipe: the side panel shows it and the list marks its row.
	---@param row table a row of the model
	local function Select(row)
		state.selectedID = row.recipeID
		state.selected = row
		UpdateAside()
		Render()
	end

	-- The list: a player-click info note above the table (prototype's .pf-note), then the header and rows.
	local note = CreateFrame("Frame", nil, host)
	note:SetHeight(28)
	note:SetPoint("TOPLEFT", bar, "BOTTOMLEFT", 0, -6)
	note:SetPoint("TOPRIGHT", bar, "BOTTOMRIGHT", 0, -6)
	Theme.Paint(note, "panel.inset")
	local noteIcon = note:CreateTexture(nil, "ARTWORK")
	noteIcon:SetSize(14, 14)
	noteIcon:SetPoint("LEFT", note, "LEFT", 8, 0)
	Theme.Icons.Bind(noteIcon, "info", "info")
	local noteText = Theme.CreateText(note, "dim", 11)
	noteText:SetPoint("LEFT", noteIcon, "RIGHT", 6, 0)
	noteText:SetPoint("RIGHT", note, "RIGHT", -8, 0)
	noteText:SetJustifyH("LEFT")
	noteText:SetWordWrap(false)
	Theme.Text.SetComposed(noteText, function() return T("unk_buy_click_note") end)

	local panel = CreateFrame("Frame", nil, host)
	panel:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -6)
	panel:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", -8, 8)
	Theme.Paint(panel, "panel")

	local head = CreateFrame("Frame", nil, panel)
	head:SetHeight(20)
	head:SetPoint("TOPLEFT", panel, "TOPLEFT", 4, -4)
	head:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -4)
	Theme.Paint(head, "table.header")

	-- The header's line has the same horizontal geometry as the rows' (the list box's inset), so the cells line up.
	local hdr = CreateFrame("Frame", nil, head)
	hdr:SetPoint("TOPLEFT", head, "TOPLEFT", VIEW_LEFT, 0)
	hdr:SetPoint("BOTTOMRIGHT", head, "BOTTOMRIGHT", -VIEW_RIGHT, 0)

	--- A header cell whose label follows the language.
	---@param labelKey string
	---@return FontString
	local function HeaderText(labelKey)
		local fs = Theme.CreateText(hdr, "colhead")
		fs:SetWordWrap(false)
		Theme.Text.SetComposed(fs, function() return T(labelKey) end)
		return fs
	end
	local hName = HeaderText("unk_col_recipe")
	hName:SetJustifyH("LEFT")
	local hSkill = HeaderText("unk_col_skill")
	hSkill:SetJustifyH("RIGHT")
	local hSource = HeaderText("unk_col_source")
	hSource:SetJustifyH("LEFT")
	local hPrice = HeaderText("unk_col_price")
	hPrice:SetJustifyH("RIGHT")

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

	if Agio.UI and Agio.UI.CreateSlimScrollBar then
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

	--- The wheel over the list or over a row icon: the rows.
	---@param delta number
	ScrollBy = function(delta)
		offset = offset - (delta or 0) * WHEEL_ROWS
		Render()
	end
	box:SetScript("OnMouseWheel", function(_, delta) ScrollBy(delta) end)
	viewport:SetScript("OnSizeChanged", function()
		Render()
	end)

	--- Places the cells of one row button by the plan: the icon stays at the left, the name and the other cells follow it.
	---@param b table the row button
	local function LayoutRow(b)
		PlaceAt(b._name, b, layout.nameX, layout.nameW)
		PlaceAt(b._skill, b, layout.skillX, layout.skillW)
		PlaceAt(b._source, b, layout.sourceX, layout.sourceW)
		PlaceAt(b._price, b, layout.priceX, layout.priceW)
		PlaceAt(b._act, b, layout.actionX + ACTION_INSET, layout.actionW - 2 * ACTION_INSET)
		PlaceAt(b._bound, b, layout.actionX + ACTION_INSET, layout.actionW - 2 * ACTION_INSET)
	end

	--- One row button of the list, created on first use: its icon, its cells and its search button.
	---@param slot number
	---@return table row button
	local function EnsureRow(slot)
		local b = pool[slot]
		if b then
			return b
		end
		---@class AgioUnknownRecipeRow: Button
		---@field _row table|nil the recipe the button shows
		---@field _bg Texture
		---@field _icon AgioUnknownRecipeIcon the recipe icon: its tooltip, and the wheel and the click of the row through it
		---@field _name FontString
		---@field _skill FontString
		---@field _source FontString
		---@field _price FontString
		---@field _act Button
		---@field _bound FontString
		local made = CreateFrame("Button", nil, viewport)
		b = made
		b._bg = b:CreateTexture(nil, "BACKGROUND")
		b._bg:SetAllPoints()
		b._icon = NewIcon(b)
		b._icon:SetPoint("LEFT", b, "LEFT", LIST_PAD, 0)
		b._icon:SetScript("OnEnter", function(self) ShowIconTip(self, b._row) end)
		b._icon:SetScript("OnLeave", HideIconTip)
		b._icon:SetScript("OnClick", function()
			if b._row then
				Select(b._row)
			end
		end)
		b._icon:SetScript("OnMouseWheel", function(_, delta) ScrollBy(delta) end)
		b._name = Theme.CreateText(b, "cell")
		b._name:SetJustifyH("LEFT")
		b._name:SetWordWrap(false)
		b._skill = Theme.CreateText(b, "cell")
		b._skill:SetJustifyH("RIGHT")
		b._source = Theme.CreateText(b, "cell")
		b._source:SetJustifyH("LEFT")
		b._source:SetWordWrap(false)
		b._price = Theme.CreateText(b, "cell")
		b._price:SetJustifyH("RIGHT")
		b._price:SetWordWrap(false)
		b._act = Theme.Button.Create(b, { text = T("unk_btn_search"), width = ACTION_MIN_W - 2 * ACTION_INSET, height = 20, onClick = function()
			SearchRecipe(b._row)
		end })
		b._bound = Theme.CreateText(b, "dim")
		b._bound:SetJustifyH("RIGHT")
		b:SetScript("OnClick", function()
			if b._row then
				Select(b._row)
			end
		end)
		b:SetScript("OnEnter", function(self)
			ShowIconTip(self, b._row)
		end)
		b:SetScript("OnLeave", HideIconTip)
		pool[slot] = b
		LayoutRow(b)
		return b
	end

	--- Plans the cells for the width the list has now, places the header and every row.
	local function Layout()
		local availW = (head:GetWidth() or 0) - VIEW_LEFT - VIEW_RIGHT
		layout = PlanColumns(availW, state.widths)
		PlaceAt(hName, hdr, layout.nameX, layout.nameW)
		PlaceAt(hSkill, hdr, layout.skillX, layout.skillW)
		PlaceAt(hSource, hdr, layout.sourceX, layout.sourceW)
		PlaceAt(hPrice, hdr, layout.priceX, layout.priceW)
		for slot = 1, #pool do
			LayoutRow(pool[slot])
		end
	end

	--- Draws the rows the filters let through, from the first one shown (the scroll position).
	Render = function()
		local list = state.filtered
		Layout()
		local viewH = viewport:GetHeight() or 0
		if viewH < ROW_H then
			viewH = ROW_H * 10
		end
		local visible = math.max(1, math.floor(viewH / ROW_H))
		local maxOff = math.max(0, #list - visible)
		if offset > maxOff then
			offset = maxOff
		end
		if offset < 0 then
			offset = 0
		end
		if scroll then
			scroll:SetRange(#list, visible)
			scroll:SetOffset(offset, true)
		end
		local y = 0
		for slot = 1, visible do
			local row = list[offset + slot]
			local b = pool[slot] or EnsureRow(slot)
			if not row then
				b:Hide()
			else
				b:SetHeight(ROW_H)
				b:ClearAllPoints()
				b:SetPoint("TOPLEFT", viewport, "TOPLEFT", 0, -y)
				b:SetPoint("TOPRIGHT", viewport, "TOPRIGHT", 0, -y)
				y = y + ROW_H
				b._row = row
				b:Show()
				if row == state.selected then
					local acc = Theme.Token("acc")
					Theme.Color(b._bg, "fill", acc[1], acc[2], acc[3], 0.18)
				else
					Theme.Stripe(b._bg, (offset + slot) % 2 == 0, 0.24, 0.10)
				end
				SetRowIcon(b._icon, row)
				FitCell(b._name, row.name or "")
				b._skill:SetText((row.skill or 0) > 0 and tostring(row.skill) or "—")
				FitCell(b._source, row.source or "—")
				PaintText(b._source, row.tradeable == true and "acc" or "muted")
				FitCell(b._price, FormatMoney(row.recipePrice, false))
				local searchable = row.tradeable == true and (tonumber(row.recipeItemID) or 0) > 0
				b._act._label:SetText(T("unk_btn_search"))
				b._act:SetShown(searchable and layout.showAction)
				b._bound:SetText(T("unk_bound"))
				b._bound:SetShown(not searchable and layout.showAction)
			end
		end
		for i = visible + 1, #pool do
			pool[i]:Hide()
		end
	end

	-- The subtitle after the profession picker: the recipes the filters let through and how many of them sell on the AH.
	---@return string
	local function Subtitle()
		local tradeable = 0
		for i = 1, #state.filtered do
			if state.filtered[i].tradeable == true then
				tradeable = tradeable + 1
			end
		end
		return " · " .. T("unk_subtitle", #state.filtered, tradeable)
	end

	--- Filters the rows again and keeps the selection on the same recipe (or the first row). The cell widths are measured only
	--- when `measure` is set: a new list (a filter, a finished build), not a price change.
	---@param measure boolean
	local function Rebuild(measure)
		state.filtered = Model.FilterUnknownRows(state.allRows, state.query, state.sourceFilter)
		if measure then
			MeasureList(state.filtered)
		end
		state.selected = nil
		for i = 1, #state.filtered do
			if state.filtered[i].recipeID == state.selectedID then
				state.selected = state.filtered[i]
				break
			end
		end
		if not state.selected and #state.filtered > 0 then
			state.selected = state.filtered[1]
		end
		state.selectedID = state.selected and state.selected.recipeID or nil
		if state.loading then
			emptyText:SetText(T("loading"))
			emptyText:Show()
		elseif #state.allRows == 0 then
			emptyText:SetText(T("unk_no_prof"))
			emptyText:Show()
		elseif #state.filtered == 0 then
			emptyText:SetText(T("unk_empty"))
			emptyText:Show()
		else
			emptyText:Hide()
		end
		local hasTradeable = false
		for i = 1, #state.filtered do
			if state.filtered[i].tradeable == true then
				hasTradeable = true
				break
			end
		end
		if searchAllBtn.SetEnabled then
			searchAllBtn:SetEnabled(hasTradeable)
		elseif hasTradeable and searchAllBtn.Enable then
			searchAllBtn:Enable()
		elseif not hasTradeable and searchAllBtn.Disable then
			searchAllBtn:Disable()
		end
		if searchAllBtn.SetAlpha then
			searchAllBtn:SetAlpha(hasTradeable and 1 or 0.45)
		end
		UpdateAside()
		Render()
	end

	--- Filters and measures the list, then redraws the window's header: its subtitle counts the recipes shown.
	ApplyFilter = function()
		Rebuild(true)
		if ctx and type(ctx.UpdateChrome) == "function" then
			ctx.UpdateChrome()
		end
	end

	--- Stops the build in progress: its slices stop, its partial rows are dropped and the last complete list stays cached.
	local function Cancel()
		if job then
			Model.CancelUnknownBuild(job)
			Agio.Log("info", LOG, "unknown.cancelled", "Unknown recipes build cancelled", { slices = job.slices })
		end
		job = nil
		jobToken = jobToken + 1
		state.loading = false
	end

	--- Runs the next slice of the build on a later frame (C_Timer); without the timer (tests) the slices run at once.
	---@param fn function
	local function Later(fn)
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(0, function()
				Agio.SafeCall(LOG, "unknown.slice", fn)
			end)
		else
			fn()
		end
	end

	local RunSlice
	--- One slice of the build: the list is shown when the build ends, and the next slice is scheduled while it runs.
	---@param token number
	RunSlice = function(token)
		if not job or token ~= jobToken then
			return
		end
		local current = job
		local st = Model.StepUnknownBuild(current)
		if st == "running" then
			Later(function() RunSlice(token) end)
			return
		end
		if st == "done" then
			job = nil
			state.loading = false
			state.allRows = current.rows
			Agio.Log("info", LOG, "unknown.built", "Unknown recipes list built", {
				recipes = #current.rows, slices = current.slices, maxSliceMs = current.maxSliceMs,
			}, current.now() - current.startedAt)
			ApplyFilter()
		end
	end

	--- Lists the unknown recipes of the open profession. Shows the loading text, then the list; the build runs in slices.
	local function Refresh()
		Cancel()
		job = Model.StartUnknownBuild()
		state.loading = true
		state.allRows = {}
		ApplyFilter()
		local token = jobToken
		Later(function() RunSlice(token) end)
	end

	--- Reprices the rows that read a moved live price (keys: map "i:<id>" -> true). The rows keep their identity, so the
	--- selection stays on the same recipe. A list still loading is priced when its build ends.
	---@param keys table<string, boolean>
	local function Reprice(keys)
		if state.loading or #state.allRows == 0 then
			return
		end
		if Model.RepriceUnknownRows(state.allRows, keys) > 0 then
			Rebuild(false)
		end
	end

	return {
		-- The guided tour's zones (UI/Tours/Professions.lua): read live by the tour, never changed by it.
		tourParts = {
			search = searchBox,
			filters = filters,
			searchAll = searchAllBtn,
			allBtn = searchAllBtn,
			note = note,
			head = head,
			rows = box,
			empty = emptyText,
			detail = asideHost,
		},
		Refresh = Refresh,
		Reprice = Reprice,
		Cancel = Cancel,
		Subtitle = Subtitle,
		getState = function()
			return state
		end,
	}
end

return UnknownTab
