-- BuyNavPanel: the left column of the Buy tab: the search box, the mode tabs (Categorías | Más vendidos), the
-- category tree, the item list box with its header line and the splitter between them. It builds the widgets and lays them
-- out; what to show in them (the category tree, the item rows, the
-- searches) stays in BuyView, which talks to this panel through the shared table `S`:
--   S.NavMode(), S.BrowseCount()                 read the view state
--   S.TopHidden()                                "Más vendidos": the hidden view is on
--   S.TopSellersOffered()                        "Más vendidos" has its tab here (false at the neutral house and without sales data)
--   S.CategoriesOffered()                        "Categorías" has its tab here (false in browse mode without a named category)
--   S.GetCatScroll/SetCatScroll, GetItemScroll/SetItemScroll
--   S.RenderNav(skipLayout), S.RenderItems()     redraw the category tree and the item list
--   S.SetItemOrder(key)                          the order menu of the item list picked a key ("", "name", "price", "mkt")
--   S.SelectMode(key)                            the mode switch picked "categories" or "topsellers" (a click saves the tab)
--   S.SetTopHidden(hidden)                       "Más vendidos": show the hidden items instead of the top list
-- and receives the panel as `N`: the widgets, the layout functions, N.Columns(topMode) (the column offsets of the
-- rows, shared by the rows and the header line), N.SetItemsScrolled(hasScroll), N.SetItemsEmpty(text),
-- N.SyncItemOrder(key) (the order menu's button shows the order the view holds) and N.SetModeSelected(key).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local VISIBLE_NAV_ROWS = 7
local VISIBLE_ITEM_ROWS = 18
-- The category tree rows (BuyView draws them at this pitch): the prototype's .ah-tr, 24 px.
local NAV_ROW_H = 24

-- Vertical grid of the left column (prototype .pn with 10 px of padding and a 1 px border): the search row sits at
-- SEARCH_TOP, the mode switch under it at MODE_TOP, and the content under the switch. Browse mode (Ver subasta) puts the mode
-- switch at the top (MODE_TOP_BROWSE), the search box under it (Categorías only) and the content under both.
local SEARCH_TOP = 11
local SEARCH_H = 30 -- the search box: the prototype's .fd, 30 high
local MODE_TOP = 49
local MODE_TOP_BROWSE = 11
local MODE_SWITCH_H = 28 -- the mode switch: the prototype's segmented control (1 px border around 26 px buttons)
local MODE_GAP = 8 -- between the mode switch and the content
local CONTENT_TOP_Y = MODE_TOP + MODE_SWITCH_H + MODE_GAP -- the search mode's strip and the tree start here
local ORDER_CHEV = 14 -- the chevron of the order button
local ORDER_PAD = 4 -- the inner padding of the order button at its right
local ORDER_GAP = 2 -- between the order button's text and its chevron
local STRIP_ROW_H = 26
-- The header line of the list: a 24 px line with 8 px under it (its 18 px button is centred in the line).
local LIST_HEAD_H = 32
local LIST_TOP_GAP = 29 -- the top of the button, above the list box
local SPLIT_HEADER_GAP = 8 -- between the rule under the tree and the header line
local BOTTOM_GAP = 11
local SCROLL_W = 6 -- the scroll bar of the tree and of the list, at the right edge of their box
local HEADER_BUTTON_H = 18
-- The share of the left column's height the category tree takes when no split is saved: the prototype's tree (All to
-- Elemental, then its scroll) sits above the item list with the "Manual" order row under it.
local NAV_SPLIT_DEFAULT = 0.48

-- The column anchors of the item list. The rows (BuyView) and the header line read these numbers through
-- BuyNavPanel.COLUMN and N.Columns, so a header always sits over its column at every text scale and list width, with
-- or without the scrollbar. The x values are offsets from the right edge of a row, negative inwards.
local COLUMN = {
	ROW_LEFT = 0, -- a row's left edge, from the left edge of the list box
	ROW_RIGHT = 0, -- a row's right edge, from the right edge of the list box, without the scrollbar
	ROW_RIGHT_SCROLL = -SCROLL_W, -- the same with the scrollbar, which takes the right edge of the box
	ICON = 16, -- click area of the hide / restore icon
	ICON_X = -3, -- right edge of the hide / restore icon
	ICON_OPTS = { iconName = "eyeoff", iconSize = 12, restAlpha = 0.6 }, -- the eye-off glyph of the prototype
	PCT_GAP = 6, -- space between the icon column and the % column
	COL_GAP = 6, -- space between two columns
	PCT_W = 45, -- the % column (a larger text scale makes it wider)
	PLAIN_PCT_X = -5, -- right edge of the % column in a list without the hide icon (every list has the % column last)
}
-- The search row: the search box, then the refresh icon at its right. The row runs from ROW_INSET on the left to ROW_INSET
-- on the right, the same edges as the mode bar below (the prototype's 1 px border and 10 px padding). The icon sits
-- vertically centred on the search box.
local ROW_INSET = 11
local ICON_SIZE = 28 -- click area of each icon: the prototype's .ib, 28 px
local ICON_GLYPH = 16 -- glyph side of the refresh icon
local ICON_GAP = 4 -- gap between the search box and the refresh icon (prototype .row gap)
local REFRESH_BUSY_ALPHA = 0.35 -- the icon is dimmed while a refresh runs
local PCT_SAMPLE = "9999%" -- the widest % the column makes room for (four digits)
local MEASURE_FALLBACK = 36 -- the width used when the client cannot measure a text

Agio.Strings.Register("ahnav", {
	search_placeholder = { es = "Buscar (separa con ;)", en = "Search (separate with ;)" },
	mode_cats = { es = "Categorías", en = "Categories" },
	mode_top = { es = "Más vendidos", en = "Top sellers" },
	sub_materials = { es = "Materiales - %d obj.", en = "Materials - %d items" },
	hidden_count = { es = "Ver ignorados", en = "View ignored" },
	hidden_view = { es = "Ignorados", en = "Ignored" },
	back_tip = { es = "Volver a la lista", en = "Back to list" },
	top_hide_tip = { es = "Ignorar de Más vendidos", en = "Ignore from Top sellers" },
	top_restore_tip = { es = "Restaurar en Más vendidos", en = "Restore in Top sellers" },
	list_delete_tip = { es = "Borrar esta lista", en = "Delete this list" },
	refresh_tip = { es = "Actualizar precios de la lista", en = "Refresh list prices" },
	empty_no_market = { es = "Sin datos de mercado todavía.", en = "No market data yet." },
	empty_no_scan = { es = "Haz un Full Scan para empezar.", en = "Run a Full Scan to get started." },
	empty_no_scan_browse = {
		es = "Haz al menos un Full Scan en la casa de subastas para ver aquí sus objetos.",
		en = "Run at least one Full Scan at the auction house to see its items here.",
	},
	empty_all_hidden = {
		es = "Todos los objetos están ignorados. Restaura alguno para verlo otra vez.",
		en = "Every item is ignored. Restore one to see it again.",
	},
	empty_hidden = { es = "No hay objetos ignorados.", en = "No ignored items." },
	empty_pick_category = { es = "Elige una categoría para ver sus objetos.", en = "Pick a category to see its items." },
	empty_category_none = { es = "No hay objetos de esta categoría en subasta", en = "Nothing in this category is for sale" },
	empty_no_answer = { es = "La casa de subastas no respondió. Vuelve a elegir la categoría.", en = "The Auction House did not answer. Pick the category again." },
	empty_search_none = { es = "Ningún objeto coincide con la búsqueda.", en = "No item matches the search." },
})

local function T(key, ...)
	return Agio.Strings.T("ahnav", key, ...)
end

--- Top of the content under the mode tabs: the search mode has its strip above it. With the mode switch hidden (one tab
--- left) the content starts where the switch would have. In browse mode the rows are the mode switch (when shown) and the
--- search box (when shown); the content starts under them.
---@param mode string
---@param switchOn boolean
---@param browse boolean
---@param searchOn boolean
---@return number
local function ContentTopY(mode, switchOn, browse, searchOn)
	if browse then
		local y = MODE_TOP_BROWSE
		if switchOn then
			y = y + MODE_SWITCH_H + MODE_GAP
		end
		if searchOn then
			y = y + SEARCH_H + MODE_GAP
		end
		return y
	end
	local top = MODE_TOP
	if switchOn then
		top = top + MODE_SWITCH_H + MODE_GAP
	end
	if mode == "search" then
		return top + STRIP_ROW_H
	end
	return top
end

---@class AgioBuyOrderButton: Button
---@field _label FontString
---@field _chev Texture

---@class TWBuyNavPanel
local BuyNavPanel = {}
Agio.UI.BuyNavPanel = BuyNavPanel
BuyNavPanel.COLUMN = COLUMN

--- True when some item of the list can show a % (it has a market value). Without one the % column is not reserved. The whole
--- list is asked, not the rows on screen, so the price column does not move while the list scrolls.
---@param items table[]
---@return boolean
function BuyNavPanel.HasPct(items)
	for i = 1, #items do
		if (tonumber(items[i].marketPrice) or 0) > 0 then
			return true
		end
	end
	return false
end

--- Where the name of an item row ends, as the distance from the row's right edge. The name takes all the room the row's own
--- figures leave: a row without a price or without a % does not keep their columns empty and cut its name.
---@param cols table the offsets of N.Columns
---@param topMode boolean "Más vendidos" has the hide icon at the right
---@param priceW number the width of the row's price text, 0 without a price
---@param pctW number the width of the row's % text, 0 without one
---@return number edge
function BuyNavPanel.NameEdge(cols, topMode, priceW, pctW)
	if priceW > 0 then
		return -cols.priceX + priceW + COLUMN.COL_GAP
	end
	if pctW > 0 then
		return -cols.pctX + pctW + COLUMN.COL_GAP
	end
	if topMode then
		return -cols.iconX + COLUMN.ICON + COLUMN.COL_GAP
	end
	return -cols.pctX
end
--- The height of one row of the item list (BuyView draws its rows at this pitch): the variation's row height, as the
--- prototype's list rows (.ah-li) take var(--rowh).
---@return number
function BuyNavPanel.ItemRowH()
	return Agio.Theme.Num("rowh") or 30
end

BuyNavPanel.NAV_ROW_H = NAV_ROW_H
BuyNavPanel.SCROLL_W = SCROLL_W

---@param root Frame the Buy view frame
---@param S table shared state accessors (see the header)
---@return table N the panel: widgets and layout functions
function BuyNavPanel.Create(root, S)
	local Theme = Agio.Theme
	local N = {}

	N.left = CreateFrame("Frame", nil, root)
	N.left:SetWidth(262)
	N.left:SetPoint("TOPLEFT", 0, 0)
	N.left:SetPoint("BOTTOMLEFT", 0, 0)
	-- The split between the tree and the list depends on the column's height: it is laid out again whenever the column is.
	N.left:SetScript("OnSizeChanged", function()
		if N.LayoutLeftPanels then
			N.LayoutLeftPanels()
		end
	end)
	-- The left column is a .pn container, the same card as the bags column of Sell and the cards of Sniper.
	Theme.Paint(N.left, "panel")

	-- The item search is the prototype search box: its magnifier, clear button and placeholder. It takes the row up to the
	-- refresh icon (SetPoint below).
	N.searchBox = Theme.Fields.CreateSearchBox(N.left, { width = 220, height = SEARCH_H, placeholder = T("search_placeholder") })
	-- The refresh of the list's prices: an icon alone at the right edge of the search row. The view runs it.
	N.refreshBtn = Agio.Kit.CreateIgnoreButton(N.left, ICON_SIZE, T("refresh_tip"), nil, {
		iconName = "refresh", iconSize = ICON_GLYPH, restAlpha = 0.7,
	})
	N.refreshBtn:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", -ROW_INSET, -(SEARCH_TOP + (SEARCH_H - ICON_SIZE) / 2))
	-- While a refresh runs the icon is dimmed (a second click stops it).
	function N.SetRefreshBusy(busy)
		N.refreshBtn:SetAlpha(busy and REFRESH_BUSY_ALPHA or 1)
	end

	-- The search box takes the rest of the row: from its left edge (ROW_INSET) up to the refresh icon.
	N.searchBox:SetPoint("TOPLEFT", ROW_INSET, -SEARCH_TOP)
	N.searchBox:SetPoint("TOPRIGHT", N.refreshBtn, "TOPLEFT", -ICON_GAP, 0)

	-- The mode switch: "Categorías | Más vendidos" as one segmented control across the full row (the same left and right
	-- edges as the search row), two equal buttons, the active one highlighted (the prototype's .ah-lmode .sg). A tab the
	-- view does not offer (S.TopSellersOffered, S.CategoriesOffered) is hidden; with one tab left the whole switch is hidden.
	-- The control paints its own active option (the accent fill with the dark text, prototype .sg button.on).
	N.modeSeg = Agio.Kit.CreateSegmented(N.left, {
		fill = true,
		height = MODE_SWITCH_H - 2,
		activeKey = "categories",
		options = {
			{ key = "categories", label = T("mode_cats") },
			{ key = "topsellers", label = T("mode_top") },
		},
		onSelect = function(key)
			S.SelectMode(key)
		end,
	})
	N.modeSeg.frame:SetPoint("TOPLEFT", ROW_INSET, -MODE_TOP)
	N.modeSeg.frame:SetPoint("TOPRIGHT", -ROW_INSET, -MODE_TOP)

	local browseLayout = false -- browse mode (Ver subasta) of the left column, set by N.SetBrowseLayout

	--- Browse mode (Ver subasta): the mode switch goes to the top, the search box under it (on the Categorías tab only, with
	--- the same box and texts as Buy, the full row, no refresh icon); the lists go under them. The view calls it with its state.
	---@param browse boolean
	function N.SetBrowseLayout(browse)
		browseLayout = browse and true or false
		N.LayoutLeftPanels()
	end

	--- Places the search row and the mode switch for the current mode: normal Buy keeps the search row above the switch; browse
	--- mode puts the switch first and the search box under it, and hides the box on the Más vendidos tab.
	---@param switchOn boolean
	---@param searchOn boolean
	local function PlaceSearchRow(switchOn, searchOn)
		N.refreshBtn:SetShown(not browseLayout)
		N.searchBox:SetShown(searchOn)
		local top = SEARCH_TOP
		if browseLayout and switchOn then
			top = MODE_TOP_BROWSE + MODE_SWITCH_H + MODE_GAP
		end
		N.searchBox:ClearAllPoints()
		N.searchBox:SetPoint("TOPLEFT", ROW_INSET, -top)
		if browseLayout then
			N.searchBox:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", -ROW_INSET, -top)
		else
			N.searchBox:SetPoint("TOPRIGHT", N.refreshBtn, "TOPLEFT", -ICON_GAP, 0)
		end
		local modeTop = browseLayout and MODE_TOP_BROWSE or MODE_TOP
		N.modeSeg.frame:ClearAllPoints()
		N.modeSeg.frame:SetPoint("TOPLEFT", ROW_INSET, -modeTop)
		N.modeSeg.frame:SetPoint("TOPRIGHT", -ROW_INSET, -modeTop)
	end

	--- Whether the mode switch is shown: only with both tabs. With one tab left it is hidden and the list takes its room.
	---@return boolean
	local function ModeSwitchShown()
		return N.modeSeg:IsOptionShown("categories") and N.modeSeg:IsOptionShown("topsellers")
	end

	--- Shows or hides the two tabs as the view offers them (the shown ones share the row). A switch with one tab left is
	--- hidden, and the list is laid out again to take the room.
	function N.LayoutModeButtons()
		N.modeSeg:SetOptionShown("categories", S.CategoriesOffered())
		N.modeSeg:SetOptionShown("topsellers", S.TopSellersOffered())
		local shown = ModeSwitchShown()
		if shown ~= N.modeSwitchShown then
			N.modeSwitchShown = shown
			N.modeSeg.frame:SetShown(shown)
			if N.LayoutLeftPanels then
				N.LayoutLeftPanels()
			end
		end
	end

	--- Draws the active tab without a click (the view changes the mode; the click path saves it).
	---@param key string
	function N.SetModeSelected(key)
		N.modeSeg:SetSelected(key, true)
	end

	-- Status strip of the search mode (the materials of a profession search). The other modes have no strip.
	local modeSubBar = CreateFrame("Frame", nil, N.left)
	modeSubBar:SetHeight(22)
	modeSubBar:SetPoint("TOPLEFT", ROW_INSET, -CONTENT_TOP_Y)
	modeSubBar:SetPoint("TOPRIGHT", -ROW_INSET, -CONTENT_TOP_Y)
	-- The strip sits where the content of the search mode starts (re-anchored by LayoutLeftPanels with the toolbar).
	local modeSubLabel = Theme.CreateText(modeSubBar, "dim", 9)
	modeSubLabel:SetPoint("LEFT", 4, 0)
	modeSubLabel:SetPoint("RIGHT", -4, 0)
	modeSubLabel:SetJustifyH("LEFT")
	modeSubLabel:SetWordWrap(false)
	modeSubBar:Hide()

	-- The category tree and the item list are lists: one panel each, the prototype's .ah-tree and .ah-list.
	N.navBox = CreateFrame("Frame", nil, N.left)
	N.navBox:SetClipsChildren(true)
	N.navBox:EnableMouseWheel(true)
	Theme.Paint(N.navBox, "panel")

	local splitHandle = CreateFrame("Button", nil, N.left)
	splitHandle:SetHeight(8)
	splitHandle:EnableMouse(true)
	local splitLine = splitHandle:CreateTexture(nil, "ARTWORK")
	splitLine:SetHeight(1)
	splitLine:SetPoint("TOPLEFT", 0, 0)
	splitLine:SetPoint("TOPRIGHT", 0, 0)
	Agio.Theme.Color(splitLine, "rule")

	-- The header line of the item list. It is anchored to the list box (see N.LayoutItemHeader), so it has the box's
	-- width and the rows' columns. Its controls: the order button, the one order menu of the Buy lists (Manual, Nombre,
	-- Precio, % del mercado; the same menu as the quick buy list), over the % column; in "Más vendidos" the hidden-items
	-- icon over the icon column; in its hidden view the title and the back control. The view keeps the order.
	N.itemsHdr = CreateFrame("Frame", nil, N.left)
	N.itemsHdr:SetHeight(HEADER_BUTTON_H)

	-- The order button: the name of the current order and a direction arrow head (or chevron when the list keeps its own
	-- order), dim, 11 px. Its menu shows the same header and entries as the quick buy list. Choosing the same order again
	-- toggles between ascending and descending.
	local orderKey, orderDir = "", nil
	local orderBtn = CreateFrame("Button", nil, N.itemsHdr)
	---@cast orderBtn AgioBuyOrderButton
	N.orderBtn = orderBtn
	orderBtn:SetHeight(HEADER_BUTTON_H)
	orderBtn:RegisterForClicks("LeftButtonUp")
	orderBtn._label = Theme.CreateText(orderBtn, "header", "dim")
	orderBtn._label:SetPoint("LEFT", orderBtn, "LEFT", 0, 0)
	orderBtn._label:SetJustifyH("LEFT")
	orderBtn._label:SetWordWrap(false)
	orderBtn._chev = orderBtn:CreateTexture(nil, "ARTWORK")
	orderBtn._chev:SetSize(ORDER_CHEV, ORDER_CHEV)
	orderBtn._chev:SetPoint("RIGHT", orderBtn, "RIGHT", -ORDER_PAD, 0)
	Agio.Theme.Icons.Bind(orderBtn._chev, "chevron_down", "dim")

	-- Sizes the button to its text (measured, so a larger text scale never cuts it) and shows the current order.
	local function SetOrderText()
		orderBtn._label:SetText(Agio.MODULES.ItemListSort.OrderText(orderKey, S.NavMode() == "topsellers"))
		if orderKey == "" then
			Agio.Theme.Icons.Bind(orderBtn._chev, "chevron_down", "dim")
		else
			Agio.Theme.Icons.Bind(orderBtn._chev, orderDir == "desc" and "down" or "up", "dim")
		end
		local labelW = Theme.MeasureText(orderBtn._label, MEASURE_FALLBACK)
		orderBtn:SetWidth(labelW + ORDER_GAP + ORDER_CHEV + ORDER_PAD)
	end

	local function OpenOrderMenu()
		---@type any[]
		local items = { { header = Agio.Strings.T("ahorder", "order_header") } }
		-- The categories have no Manual order (theirs is the name order); the ranking calls its own order "Ventas".
		local mode = S.NavMode()
		local keys = mode == "categories" and Agio.MODULES.ItemListSort.NAMED_ORDERS or Agio.MODULES.ItemListSort.ORDERS
		for i = 1, #keys do
			local key = keys[i]
			local active = orderKey == key
			items[#items + 1] = {
				label = Agio.MODULES.ItemListSort.OrderText(key, mode == "topsellers"),
				active = active,
				afterIcon = (active and key ~= "") and (orderDir == "desc" and "down" or "up") or nil,
				onClick = function() S.SetItemOrder(key) end,
			}
		end
		Theme.Menu.Show(orderBtn, items)
	end
	orderBtn:SetScript("OnClick", OpenOrderMenu)
	orderBtn:SetScript("OnEnter", function()
		Agio.Theme.Text.Apply(orderBtn._label, "header", "text")
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" then
			tip:SetOwner(orderBtn, "ANCHOR_LEFT")
			tip:SetText(Agio.Strings.T("ahorder", "tip_order"))
			tip:Show()
		end
	end)
	orderBtn:SetScript("OnLeave", function()
		Agio.Theme.Text.Apply(orderBtn._label, "header", "dim")
		if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end)

	--- The view's order: the button shows its name and direction arrow head.
	---@param key string
	---@param dir string|nil
	function N.SyncItemOrder(key, dir)
		orderKey = key or ""
		orderDir = Agio.MODULES.ItemListSort.ValidDir(orderKey, dir)
		SetOrderText()
	end
	SetOrderText()

	-- Measures the widest text of the % column (a four-digit value) on a transparent FontString, so the price column keeps
	-- its place on every row.
	local measurer = Theme.CreateText(N.itemsHdr, "small", "text")
	measurer:SetAlpha(0)
	measurer:SetPoint("TOPLEFT", N.itemsHdr, "TOPLEFT", 0, 0)
	local function WidthOf(text)
		measurer:SetText(text)
		local w = Theme.MeasureText(measurer, MEASURE_FALLBACK)
		measurer:SetText("")
		return w
	end

	-- The hidden-items toggle of the "Más vendidos" mode: the eye-off icon alone over the rows' hide icons (prototype ah.js
	-- listHead). A click opens the hidden list.
	N.topHiddenBtn = Agio.Kit.CreateIgnoreButton(N.itemsHdr, COLUMN.ICON, T("hidden_count"), function()
		S.SetTopHidden(true)
	end, COLUMN.ICON_OPTS)
	N.topHiddenBtn:Hide()

	-- The hidden view header: the title "Ignorados" on the left, the back control (the open eye) over the icon column.
	N.topHiddenTitle = Theme.CreateText(N.itemsHdr, "dim", 11)
	N.topHiddenTitle:SetPoint("LEFT", N.itemsHdr, "LEFT", 0, 0)
	N.topHiddenTitle:SetWordWrap(false)
	N.topHiddenTitle:SetText(T("hidden_view"))
	N.topHiddenTitle:Hide()
	N.topBackBtn = Agio.Kit.CreateIgnoreButton(N.itemsHdr, COLUMN.ICON, T("back_tip"), function()
		S.SetTopHidden(false)
	end, { iconName = "eye", iconSize = 12, restAlpha = 0.8 })
	local function PaintBackIcon()
		Theme.Color(N.topBackBtn._icon, "accent")
	end
	PaintBackIcon()
	if Theme.OnChange then
		Theme.OnChange(PaintBackIcon)
	end
	N.topBackBtn:Hide()

	N.itemsBox = CreateFrame("Frame", nil, N.left)
	N.itemsBox:SetClipsChildren(true)
	N.itemsBox:EnableMouseWheel(true)
	Theme.Paint(N.itemsBox, "panel")

	-- Empty state of the item list (the prototype's .empty): shown only when the view passes a text (see SetItemsEmpty).
	local itemsEmpty = Agio.UI.OfferGrid.CreateListEmpty(N.itemsBox)
	--- Shows the empty state with its text and its icon (a Theme icon name), or hides it when `text` is nil.
	---@param text string|nil
	---@param icon string|nil
	function N.SetItemsEmpty(text, icon)
		itemsEmpty:Set(text, icon)
	end

	-- Loading state of the item list: rows with no text that breathe while the list is prepared.
	local itemsSkeleton = Agio.UI.OfferGrid.CreateListSkeleton(N.itemsBox)
	---@param loading boolean
	function N.SetItemsLoading(loading)
		itemsSkeleton:Set(loading, BuyNavPanel.ItemRowH())
	end

	local function CreateBoxScrollAdapter(box, onScrollOffset)
		local bar = Agio.UI and Agio.UI.CreateSlimScrollBar and Agio.UI.CreateSlimScrollBar(box, {
			width = SCROLL_W,
			onScroll = onScrollOffset,
		})
		---@cast bar AgioSlimScrollBar|nil
		if bar then
			bar:SetPoint("TOPRIGHT", box, "TOPRIGHT", 0, 0)
			bar:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", 0, 0)
			bar:SetFrameLevel(box:GetFrameLevel() + 5)
		end
		local ind = {}
		function ind:Update(total, visible, offset)
			if not bar then
				return false
			end
			bar:SetRange(total or 0, visible or 0)
			bar:SetOffset(offset or 0, true)
			return (total or 0) > (visible or 0)
		end
		return ind, bar
	end

	N.navScrollInd = CreateBoxScrollAdapter(N.navBox, function(offset)
		local nextOff = math.floor((offset or 0) + 0.5)
		if nextOff ~= S.GetCatScroll() then
			S.SetCatScroll(nextOff)
			S.RenderNav(true)
		end
	end)
	N.itemsScrollInd = CreateBoxScrollAdapter(N.itemsBox, function(offset)
		local nextOff = math.floor((offset or 0) + 0.5)
		if nextOff ~= S.GetItemScroll() then
			S.SetItemScroll(nextOff)
			S.RenderItems()
		end
	end)

	N.visibleNavRows = VISIBLE_NAV_ROWS
	N.visibleItemRows = VISIBLE_ITEM_ROWS
	local oc = Agio.MODULES and Agio.MODULES.OfferColumns
	---@type number|nil
	local savedSplit = oc and oc.GetBuySplitRatio and oc.GetBuySplitRatio() or nil
	if not savedSplit then
		local layout = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah_buy")
		savedSplit = type(layout) == "table" and tonumber(layout.splitRatio) or nil
	end
	N.navSplitRatio = (savedSplit and savedSplit >= 0.20 and savedSplit <= 0.75) and savedSplit or NAV_SPLIT_DEFAULT
	local currentSplitAvail = 360
	N.isDraggingSplit = false

	local splitHighlighted = false
	local function UpdateSplitVisual(highlighted)
		splitHighlighted = highlighted and true or false
		if highlighted then
			local acc = Theme.Token("acc")
			Agio.Theme.Color(splitLine, "line", acc[1], acc[2], acc[3], 0.90)
		else
			Agio.Theme.Color(splitLine, "rule")
		end
	end
	-- The split handle is repainted at once on a palette change, in the state it is in.
	Theme.OnChange(function() UpdateSplitVisual(splitHighlighted) end)

	function N.CalcBoxRows(box, rowH, fallbackH)
		local h = box and box:GetHeight() or 0
		if not h or h < rowH then
			h = fallbackH or rowH
		end
		return math.max(1, math.floor((h - 2) / rowH))
	end

	N.isLayouting = false

	-- The strip shows the search status; the lists mode shows its own controls in the same row.
	function N.UpdateModeSubBar()
		local mode = S.NavMode()
		modeSubBar:SetShown(mode == "search")
		if mode == "search" then
			modeSubLabel:SetText(T("sub_materials", S.BrowseCount()))
		end
	end

	--- Width of the % column: the widest four-digit value. Every row reserves this slot.
	local function PctSlotWidth()
		return math.max(COLUMN.PCT_W, WidthOf(PCT_SAMPLE))
	end

	--- The column offsets of the item list for the current list: the rows and the header line both place their
	--- controls with these numbers. The scrollbar moves the right edge of the rows (see N.SetItemsScrolled).
	---@param topMode boolean "Más vendidos" has the hide icon column, to the right of the % column
	---@param withPct boolean|nil false when no item of the list has a %: the price takes that column
	---@return table cols { rowLeft, rowRight, iconX, pctX, priceX }
	function N.Columns(topMode, withPct)
		local cols = {
			rowLeft = COLUMN.ROW_LEFT,
			rowRight = N.itemsScrolled and COLUMN.ROW_RIGHT_SCROLL or COLUMN.ROW_RIGHT,
			iconX = COLUMN.ICON_X,
		}
		-- Every list reads item, Precio, %MKT: the % column is the last one, the price column sits left of it.
		cols.pctX = topMode and (COLUMN.ICON_X - COLUMN.ICON - COLUMN.PCT_GAP) or COLUMN.PLAIN_PCT_X
		cols.priceX = withPct == false and cols.pctX or (cols.pctX - PctSlotWidth() - COLUMN.COL_GAP)
		return cols
	end

	--- Lays out the header line for the current mode, from the columns of the rows.
	function N.LayoutItemHeader()
		local topMode = S.NavMode() == "topsellers"
		local hiddenView = topMode and S.TopHidden()
		local cols = N.Columns(topMode)
		local hdr = N.itemsHdr
		hdr:ClearAllPoints()
		hdr:SetPoint("TOPLEFT", N.itemsBox, "TOPLEFT", cols.rowLeft, LIST_TOP_GAP)
		-- The line takes the whole width of the box: the scroll bar only narrows the rows. Its icons keep over the rows' icons.
		hdr:SetPoint("TOPRIGHT", N.itemsBox, "TOPRIGHT", topMode and cols.rowRight or 0, LIST_TOP_GAP)

		-- The order button keeps its place over the % column in every mode, also in the hidden view.
		N.orderBtn:ClearAllPoints()
		N.orderBtn:SetPoint("RIGHT", hdr, "RIGHT", cols.pctX, 0)
		local topShown = topMode and not hiddenView
		N.topHiddenBtn:SetShown(topShown)
		if topShown then
			N.topHiddenBtn:ClearAllPoints()
			N.topHiddenBtn:SetPoint("RIGHT", hdr, "RIGHT", cols.iconX, 0)
		end

		-- The hidden view: the title on the left, the back control over the rows' restore icons.
		N.topHiddenTitle:SetShown(hiddenView)
		N.topBackBtn:SetShown(hiddenView)
		if hiddenView then
			N.topBackBtn:ClearAllPoints()
			N.topBackBtn:SetPoint("RIGHT", hdr, "RIGHT", cols.iconX, 0)
		end
	end

	--- The item list reports whether its rows have the scrollbar: the rows and the header line take that right edge.
	---@param hasScroll boolean
	function N.SetItemsScrolled(hasScroll)
		N.itemsScrolled = hasScroll and true or false
		N.LayoutItemHeader()
	end

	function N.LayoutLeftPanels()
		if N.isLayouting then return end
		N.isLayouting = true
		N.navBox:ClearAllPoints()
		splitHandle:ClearAllPoints()
		N.itemsBox:ClearAllPoints()

		N.UpdateModeSubBar()
		local leftH = N.left:GetHeight()
		if not leftH or leftH < 120 then leftH = 520 end
		local mode = S.NavMode()
		local switchOn = ModeSwitchShown()
		-- The box is searched on the Categorías tab only (browse mode): on the other tab it is hidden, its text kept.
		local searchOn = not browseLayout or mode == "categories"
		PlaceSearchRow(switchOn, searchOn)
		local navTop = ContentTopY(mode, switchOn, browseLayout, searchOn)
		N.contentTop = navTop
		modeSubBar:ClearAllPoints()
		modeSubBar:SetPoint("TOPLEFT", ROW_INSET, -ContentTopY("", switchOn, browseLayout, searchOn))
		modeSubBar:SetPoint("TOPRIGHT", -ROW_INSET, -ContentTopY("", switchOn, browseLayout, searchOn))
		if mode == "search" or mode == "topsellers" then
			N.navBox:Hide()
			splitHandle:Hide()
			local boxTop = navTop + LIST_HEAD_H
			N.itemsBox:SetPoint("TOPLEFT", ROW_INSET, -boxTop)
			N.itemsBox:SetPoint("BOTTOMRIGHT", -ROW_INSET, BOTTOM_GAP)
			N.visibleItemRows = N.CalcBoxRows(N.itemsBox, BuyNavPanel.ItemRowH(), math.max(60, leftH - (boxTop + BOTTOM_GAP)))
		else
			N.navBox:Show()
			splitHandle:Show()

			-- The space the tree and the list share: the splitter and the header line take their own gaps.
			local splitChrome = SPLIT_HEADER_GAP + LIST_HEAD_H + BOTTOM_GAP
			local avail = math.max(80, leftH - navTop - splitChrome)
			-- The saved ratio is the share of the panel's inner height the tree takes (the prototype's .ah-tree max-height: 40%
			-- of .ah-left), so the tree is the same height in every mode; the drag reads the same base.
			currentSplitAvail = math.max(80, leftH - 2 * ROW_INSET)
			local minPane = math.min(84, math.floor(avail * 0.45))
			local maxNavH = math.max(minPane, avail - minPane)
			local navH = math.floor(currentSplitAvail * N.navSplitRatio)
			if navH < minPane then navH = minPane end
			if navH > maxNavH then navH = maxNavH end

			N.navBox:SetPoint("TOPLEFT", ROW_INSET, -navTop)
			N.navBox:SetPoint("TOPRIGHT", -ROW_INSET, -navTop)
			N.navBox:SetHeight(navH)
			N.visibleNavRows = N.CalcBoxRows(N.navBox, NAV_ROW_H, navH)

			splitHandle:SetPoint("TOPLEFT", N.left, "TOPLEFT", ROW_INSET, -(navTop + navH - 1))
			splitHandle:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", -ROW_INSET, -(navTop + navH - 1))

			local boxTop = navTop + navH + SPLIT_HEADER_GAP + LIST_HEAD_H
			N.itemsBox:SetPoint("TOPLEFT", ROW_INSET, -boxTop)
			N.itemsBox:SetPoint("BOTTOMRIGHT", -ROW_INSET, BOTTOM_GAP)
			N.visibleItemRows = N.CalcBoxRows(N.itemsBox, BuyNavPanel.ItemRowH(), math.max(minPane, leftH - (boxTop + BOTTOM_GAP)))
		end
		N.LayoutItemHeader()
		N.isLayouting = false
	end

	-- "search" (reagent results from a profession) hides the left tree and gives the item list
	-- the full height, like "topsellers" does.

	splitHandle:SetScript("OnEnter", function() UpdateSplitVisual(true) end)
	splitHandle:SetScript("OnLeave", function()
		if not N.isDraggingSplit then UpdateSplitVisual(false) end
	end)
	splitHandle:SetScript("OnMouseDown", function(_, btn)
		if btn ~= "LeftButton" then return end
		N.isDraggingSplit = true
		UpdateSplitVisual(true)
	end)
	local function StopSplitDrag()
		if not N.isDraggingSplit then return end
		N.isDraggingSplit = false
		UpdateSplitVisual(splitHandle:IsMouseOver())
	end
	splitHandle:SetScript("OnMouseUp", StopSplitDrag)
	splitHandle:SetScript("OnHide", StopSplitDrag)
	splitHandle:SetScript("OnUpdate", function()
		if not N.isDraggingSplit then return end
		if _G.IsMouseButtonDown and not _G.IsMouseButtonDown("LeftButton") then
			StopSplitDrag()
			return
		end
		local scale = N.left:GetEffectiveScale()
		local navTopY = N.navBox:GetTop()
		if not scale or scale <= 0 or not navTopY or currentSplitAvail <= 0 then
			return
		end
		local cursorY = select(2, _G.GetCursorPosition()) / scale
		local ratio = math.max(0.20, math.min(0.75, (navTopY - cursorY) / currentSplitAvail))
		if math.abs(ratio - N.navSplitRatio) < 0.005 then
			return
		end
		N.navSplitRatio = ratio
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and oc.SetBuySplitRatio then
			oc.SetBuySplitRatio(ratio)
		elseif Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah_buy", { splitRatio = ratio })
		end
		N.LayoutLeftPanels()
		S.RenderNav(true)
		S.RenderItems()
	end)

	-- Scalable text: the mode tabs and the header line are measured again when the text scale changes.
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(function()
			N.LayoutModeButtons()
			SetOrderText()
			N.LayoutLeftPanels()
		end)
	end

	return N
end

return BuyNavPanel
