local Agio = _G.Agio or {}
_G.Agio = Agio

local BuyView = {}
Agio.UI.BuyView = BuyView

local VISIBLE_NAV_ROWS = 7
local VISIBLE_ITEM_ROWS = 18
-- Lazy rows of the offline browse lists (a picked category): only this many rows are built at open and
-- the next ones as the list scrolls, while the scrollbar keeps the whole list's length.
local BROWSE_CHUNK = 24
local ORDER_MS = 6 -- the time a frame gives to the order of a list
-- An order by price reads the prices of a part of the list, never of a whole category: the first part, then one more each time the
-- player scrolls past the ordered rows.
local ORDER_BLOCK, ORDER_NEXT = 300, 100
local ORDER_COVER_FRAMES = 3 -- an order that takes longer than this many frames shows the loading rows
-- The page header above the left column and the centre: the title and the catalogue count (see the page header in Create).

-- The offers header card: its height with one line and with two, the gap between the lines and the star's button.
local HEAD_ONE_H, HEAD_TWO_H, HEAD_LINE_GAP, HEAD_STAR = 48, 86, 10, 28
local LEGEND_LINE = 15 -- a line of the 11 px legend (.ah-legend)

-- An order-menu key stored in the layout; an unknown value reads as Manual.
local function ValidOrderKey(value)
	if type(value) ~= "string" then
		return ""
	end
	local keys = Agio.MODULES.ItemListSort.ORDERS
	for i = 1, #keys do
		if keys[i] == value then
			return value
		end
	end
	return ""
end
local LANGUAGE_CHANGED = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.LANGUAGE_CHANGED)
	or "LANGUAGE_CHANGED"

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		browse_waiting = {
			es = "Esperando a que la casa de subastas esté lista...",
			en = "Waiting for the auction house to be ready...",
		},
		loading_search = { es = "Buscando...", en = "Searching..." },
		loading_list = { es = "Buscando lista...", en = "Searching list..." },
		loading_offers = { es = "Cargando ofertas...", en = "Loading offers..." },
		-- The non-blocking mark of a search answered over the offers already on screen (see SelectItem).
		updating_offers = { es = "Actualizando...", en = "Updating..." },
		loading_reagent = { es = "Buscando materiales...", en = "Searching materials..." },
		loading_materials = { es = "Buscando %d materiales...", en = "Searching %d materials..." },
		buy_quantity = { es = "Cantidad", en = "Quantity" },
		buy_legend = {
			es = "clic izq: resaltar · clic medio: lote rentable tras la comisión",
			en = "left click: highlight · middle click: profitable batch after fees",
		},
		offers_refresh = { es = "Actualizar ofertas", en = "Refresh offers" },
		offers_refresh_tip = {
			es = "Vuelve a pedir a la subasta las ofertas de este objeto. Atajo: tecla R",
			en = "Ask the auction house again for this item's offers. Shortcut: R key",
		},
		buy_catalog_count = { es = "%d objetos en el catálogo", en = "%d items in the catalogue" },
		buy_offer_mine = { es = "Tuya", en = "Yours" },
		buy_pick_item = { es = "Selecciona un objeto para ver sus ofertas", en = "Select an item to see its offers" },
		buy_pick_title = { es = "Selecciona un objeto", en = "Select an item" },
		buy_goblin_no_margin = {
			es = "|cffFF4D4DSin margen tras la comisión|r | |cff999999neto|r %s/u",
			en = "|cffFF4D4DNo margin after fees|r | |cff999999net|r %s/u",
		},
		buy_goblin_summary = {
			es = "%s | %s | |cff999999gasto|r %s | |cff999999ganancia|r %s",
			en = "%s | %s | |cff999999spend|r %s | |cff999999profit|r %s",
		},
		buy_goblin_units_one = { es = "|cff0CD272%d ud|r", en = "|cff0CD272%d unit|r" },
		buy_goblin_units_many = { es = "|cff0CD272%d uds|r", en = "|cff0CD272%d units|r" },
		buy_goblin_batches_one = { es = "|cff999999%d lote|r", en = "|cff999999%d batch|r" },
		buy_goblin_batches_many = { es = "|cff999999%d lotes|r", en = "|cff999999%d batches|r" },
		buy_row_quote = {
			es = "|cff0CD272%d uds|r | |cff999999cotización|r %s",
			en = "|cff0CD272%d units|r | |cff999999quote|r %s",
		},
		refresh_progress = { es = "Actualizando precios %d/%d", en = "Updating prices %d/%d" },
		refresh_empty = { es = "No hay objetos que actualizar.", en = "No items to refresh." },
		-- The grid's note of a selected item with no offers (OfferCheck): the check found none, or the house did not answer.
		offer_nobody = { es = "Nadie vende este objeto ahora.", en = "Nobody sells this item right now." },
		offer_waiting = {
			es = "No hay cotización. Esperando una nueva...",
			en = "There is no quote. Waiting for a new one...",
		},
		offer_silent = {
			es = "La subasta no respondió. Pulsa R para intentar de nuevo.",
			en = "The auction house did not answer. Press R to try again.",
		},
		refresh_refused_fullscan = {
			es = "Espera a que termine el Full Scan para actualizar precios.",
			en = "Wait for the Full Scan to finish before refreshing prices.",
		},
		refresh_refused_sniper = {
			es = "Detén el Sniper para actualizar precios.",
			en = "Stop the Sniper before refreshing prices.",
		},
		refresh_refused_deals = {
			es = "Espera a que termine la actualización de Deals.",
			en = "Wait for the Deals refresh to finish.",
		},
		refresh_refused_buy = {
			es = "Espera a que termine la actualización de Comprar.",
			en = "Wait for the Buy refresh to finish.",
		},
		refresh_refused_quick = {
			es = "Espera a que termine la actualización de las listas.",
			en = "Wait for the lists refresh to finish.",
		},
		refresh_refused_sell = {
			es = "Espera a que termine la actualización de Vender.",
			en = "Wait for the Sell refresh to finish.",
		},
		refresh_refused_browse = {
			es = "Abre la casa de subastas para actualizar precios.",
			en = "Open the Auction House to refresh prices.",
		},
	})
end

local function Text(key, ...)
	return Agio.Strings and Agio.Strings.T("ah", key, ...) or tostring(key)
end

-- Texts of the left column (BuyNavPanel's namespace), used by the item list's rows and empty state.
local function NavText(key, ...)
	return Agio.Strings and Agio.Strings.T("ahnav", key, ...) or tostring(key)
end

-- The category tree (module level, so the locals of BuyView.Create stay within the Lua 5.1 limit). The first row has no
-- filter and counts the whole catalogue; a category counts its named items (BrowseIndex.CountNodes).
local TRADE_GOODS_CLASS = 7
--- The browse catalogue, when it is built. nil while the index is built in slices: the lists wait for it (BROWSE_INDEX_CHANGED).
local function CatalogIndex()
	return Agio.MODULES.BrowseIndex.Peek()
end

--- The key of a tree node's filters: a parent and its first subcategory can share their first filter (issue #266).
---@param node table
---@return string
local function NodeKey(node)
	local parts = {}
	for i = 1, #(node.filters or {}) do
		local f = node.filters[i]
		parts[#parts + 1] = tostring(f.classID) .. ":" .. tostring(f.subClassID)
	end
	return node.filters and table.concat(parts, ",") or "none"
end

-- The last tree flattened for the counts, by identity: the tree of the browse mode is the same table while it holds.
local flatFor, flatNodes = nil, {}

---@param tree table[]
---@return table[] nodes { key, filters } of every category and subcategory of the tree
local function FlatNodes(tree)
	if tree == flatFor then
		return flatNodes
	end
	local out = {}
	local function walk(list)
		for i = 1, #list do
			local node = list[i]
			out[#out + 1] = { key = NodeKey(node), filters = node.filters }
			if type(node.subCategories) == "table" then
				walk(node.subCategories)
			end
		end
	end
	walk(tree)
	flatFor, flatNodes = tree, out
	return out
end

--- The item counts of every row of the tree, by row key (NodeKey), counted in one sliced pass (BrowseIndex.CountNodes). nil while
--- the pass runs: the rows then show no count, and BROWSE_COUNTS_CHANGED redraws them when it is done.
---@param tree table[]
---@param view string "browse" | "live": each keeps its own pass, so two views on screen never restart each other's
---@return table<string, integer>|nil counts
local function CountsOf(tree, view)
	local index = CatalogIndex()
	if not index then
		return nil
	end
	return Agio.MODULES.BrowseIndex.CountNodes(index, FlatNodes(tree), function()
		if Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("BROWSE_COUNTS_CHANGED")
		end
	end, nil, view)
end

--- The Trade Goods class is open in the tree at first, as the prototype's state has it ("Objetos de comercio" open).
---@param node table
---@return boolean
local function OpenByDefault(node)
	local flt = node.filters and node.filters[1]
	return flt ~= nil and flt.classID == TRADE_GOODS_CLASS and flt.subClassID == nil
end

-- Two cells of the offers table read as the prototype's (ah.js OFFER_COLS): VEND. is the plain number of sellers, and
-- GANANCIA is the profit of the row signed in the good or bad colour. The other cells keep OfferColumns' text (the prices
-- go through Agio.Money). Module level, so the locals of BuyView.Create stay within the Lua 5.1 limit.

--- What the row's units sell for after the auction cut at the target price (the middle-click target),
--- less what the row costs (copper): the same calculation as BuyLot.ProfitBatch. nil when there is no target price.
---@param offer table
---@param targetPrice number|nil copper
---@return number|nil
local function RowProfit(offer, targetPrice)
	return Agio.MODULES.BuyLot.RowProfitAtTarget(offer, targetPrice)
end

--- The text of one offer cell: the owners and the profit as the prototype draws them, every other cell from OfferColumns.
---@param key string the offer column key
---@param offer table
---@param ctx table the OfferColumns context of the row
---@param profit number|nil the row's profit (RowProfit)
---@return string
local function OfferCellText(key, offer, ctx, profit)
	if key == "owners" then
		local owners = tonumber(offer.ownerCount) or 0
		if owners > 0 then
			-- The player's own offer keeps its "Tuya" mark beside the number.
			return offer.isMine and (tostring(owners) .. " " .. Agio.Theme.ColorCode("good") .. Text("buy_offer_mine") .. "|r") or tostring(owners)
		end
	elseif key == "flip" then
		-- An unknown profit leaves the cell empty (the Buy listings never show a dash).
		if profit == nil then
			return ""
		end
		-- Agio.Money signs the profit and gives it the good or bad colour, the unit letters in their coin colour.
		return Agio.Money.FormatCompact(profit, true)
	end
	return Agio.MODULES.OfferColumns.FormatCell(key, ctx, "")
end

--- The Buy view (BuyView.Create): its root frame and the methods the Auction House window and the tests call on it.
---@class AHBuyView: Frame
---@field tourParts table the frames of the guided tour's zones (firstBuy is a function that returns the frame of the moment)
---@field tour table the guided tour preview helpers (SelectFirstItem, MarkFirstOffer, ClearTourMark, OnOffersReady)
---@field SearchReagents fun(self: AHBuyView, payload: table): boolean
---@field CancelReagentSearch fun(self: AHBuyView)
---@field SetColumnWidths fun(self: AHBuyView, leftW: number, sideW: number)
---@field SetSideWidth fun(self: AHBuyView, sideW: number)
---@field QuickRefresh fun(self: AHBuyView)
---@field RefreshPricesAfterHouseChange fun(self: AHBuyView)
---@field RefreshListsAfterFullScan fun(self: AHBuyView)
---@field CancelParkedQuery fun(self: AHBuyView, reason: string): boolean
---@field PickCategoryForTests fun(self: AHBuyView, id: string, withoutRedraw: boolean|nil): boolean
---@field Refresh fun(self: AHBuyView)
---@field GetSelectedItem fun(self: AHBuyView): table|nil
---@field GetSelectedItemId fun(self: AHBuyView): number|nil
---@field SelectItemForTests fun(self: AHBuyView, item: table)
---@field QuantityBoxForTests fun(self: AHBuyView): AgioKitInlineField
---@field LayoutHeaderForTests fun(self: AHBuyView, width: number): table
---@field CatalogCountForTests fun(self: AHBuyView): integer|nil
---@field SelectItemById fun(self: AHBuyView, id: number, source: string|nil): boolean
---@field SearchText fun(self: AHBuyView, text: string): boolean
---@field GetBrowseItems fun(self: AHBuyView): table
---@field BrowseLoadStateForTests fun(self: AHBuyView): table
---@field SetItemOrderForTests fun(self: AHBuyView, key: string)
---@field IsCategoryListedForTests fun(self: AHBuyView, id: string): boolean
---@field IsListLoadingForTests fun(self: AHBuyView): boolean
---@field SelectModeForTests fun(self: AHBuyView, key: string)
---@field ResetItemSort fun(self: AHBuyView)
---@field ApplyBrowseMode fun(self: AHBuyView, on: boolean)
---@field IsBrowseMode fun(self: AHBuyView): boolean
---@field BrowseLayoutForTests fun(self: AHBuyView): table
---@field SearchBoxForTests fun(self: AHBuyView): table
---@field CategoryRowsForTests fun(self: AHBuyView): table[]
---@field ModeSwitchForTests fun(self: AHBuyView): table
---@field RefreshTopSellersOfferedForTests fun(self: AHBuyView)
---@field SetOffersStale fun(self: AHBuyView, stale: boolean)
---@field IsOffersStale fun(self: AHBuyView): boolean
---@field OffersRefreshButtonForTests fun(self: AHBuyView): AgioBuyOffersRefreshButton

--- An offer row of the Buy view's offer grid (pooled).
---@class AHBuyOfferRow: Button
---@field _rule Texture
---@field _bg Texture
---@field _bar Texture
---@field _cells table
---@field _view Frame
---@field _buy AHOfferBuyButton

--- An item row of the Buy view's item list (pooled): the star, the icon and the name, the price and the % of market.
---@class AHBuyItemRow: AHListRow
---@field _favAllowed boolean|nil
---@field _favOn boolean|nil
---@field ShowStar fun(self: AHBuyItemRow)
---@field _favBtn Button
---@field _favTex Texture the favorite ribbon: filled in the accent, or an empty outline
---@field _favBase Texture the dark ribbon under it, so it reads over any item picture
---@field _icoBox Frame
---@field _ico Texture
---@field _name FontString
---@field _tipHit Frame
---@field _price FontString
---@field _pct FontString
---@field _hideBtn Button
---@field _restoreBtn Button
---@field _item table|nil the item the row shows
---@field _selectable boolean|nil

--- A category button of the Buy view's navigation (pooled).
---@class AHBuyNavButton: AHListRow
---@field _lbl FontString
---@field _expander FontString the "+" or "−" glyph of a parent row (empty for the others)
---@field _count FontString the item count, right-aligned
---@field _navActive boolean|nil the row is the selected one (set at each draw)

-- The category picked last, for this session only: closing and opening the Auction House keeps it, and the first opening after a
-- login or a reload has none (the list then asks for one).
local sessionCategoryId = nil ---@type string|nil

local function SavedBuyCategoryId()
	return sessionCategoryId
end

local function SaveBuyCategoryId(id)
	sessionCategoryId = type(id) == "string" and id ~= "" and id or nil
end

--- Offline tests: the category kept for the session (nil: none, as after a login).
---@param id string|nil
function BuyView.KeepCategoryForTests(id)
	SaveBuyCategoryId(id)
end

local function FindCategoryNode(cats, id)
	if type(id) ~= "string" or id == "" then
		return nil
	end
	for i = 1, #cats do
		local c = cats[i]
		if c.id == id then
			return c
		end
		if type(c.subCategories) == "table" then
			for j = 1, #c.subCategories do
				local s = c.subCategories[j]
				if s.id == id then
					return s
				end
			end
		end
	end
	return nil
end

---@param parent Frame
---@param sideChart AHSideChartPanel
---@param executePurchase fun(request: table) Agio.AH.Purchase.Execute: every purchase goes through it
---@return AHBuyView
function BuyView.Create(parent, sideChart, executePurchase)
	local Theme = Agio.Theme
	local BV = Agio.MODULES.BuyValidation
	local Lists = Agio.MODULES.ShoppingLists
	local OfferColumns = Agio.MODULES.OfferColumns
	local GridHScroll = Agio.UI.GridHScroll
	local ListPrices = Agio.MODULES.ListPrices
	local PriceRefresh = Agio.MODULES.PriceRefresh
	local COLUMN = Agio.UI.BuyNavPanel.COLUMN -- the column anchors shared with the header line (BuyNavPanel)
	local ITEM_ROW_H = 30 -- the height of an item row of the list: the variation's row height, read at each draw (RenderItems)
local ITEM_ICON_BOX = 24 -- the icon box of an item row: the prototype's 24 px .ico
local ITEM_ROW_PAD = 6 -- the left padding of an item row (the prototype's .ah-li)
local NAV_ROW_RISE = 1 -- the first tree row starts 1 px over its box: the 18 px rows stand for the prototype's 17 px ones and a 1 px gap
local ITEM_NAME_GAP = 8 -- between the icon and the name
local NAV_ROW_H = Agio.UI.BuyNavPanel.NAV_ROW_H -- the height of a category tree row (BuyNavPanel)

	local root = CreateFrame("Frame", nil, parent)
	---@cast root AHBuyView
	root:SetAllPoints()

	-- The saved buy-list tab (D16): windowLayout.ah.buyListTab = "cats" | "top"; anything else reads as "cats".
	local function SavedBuyTab()
		local layout = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah")
		local tab = type(layout) == "table" and layout.buyListTab or nil
		return tab == "top" and "topsellers" or "categories"
	end

	local function SaveBuyTab(mode)
		if mode ~= "categories" and mode ~= "topsellers" then
			return
		end
		if Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah", { buyListTab = mode == "topsellers" and "top" or "cats" })
		end
	end

	-- "categories" | "topsellers" | "search" (the materials of a profession search)
	local navMode = SavedBuyTab()
	local lastTab = navMode
	local selectedCatId = SavedBuyCategoryId()
	local selectedCatFilters = nil
	local selectedCatImplicitFilter = nil
	local expandedCats = {}
	local catScrollOffset = 0
	local itemScrollOffset = 0
	local offerScrollOffset = 0
	local visibleOfferRows = 16
	-- The prototype's row height (ah.js: --rowh 30px in the default look).
	local OFFER_ROW_H, OFFER_SCROLL_W = Theme.Num("rowh") or 30, 6

	local browseItems = {}
	---@type table|nil
	local selectedItem = nil
	local listQueue = {}
	local listQueueIdx = 0
	local listAccum = {}
	-- True while a browse query sent by this view (Categories, text search) waits for its answer.
	local browseAwaiting = false
	-- The order menu of the item list (Manual, Nombre, Precio, % del mercado): saved in the Auction House layout, last used
	-- after closing or reloading. itemOrder is the key in use: "" (the list's own order), "name", "price" or "mkt". The
	-- categories have no order of their own but the name's: there a saved "" is used as "name" (N.UseModeOrder).
	-- browseItems keeps the order the results came in; the list is always drawn through DisplayedItems.
	local itemOrder = ValidOrderKey((Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah") or {}).itemOrder)
	local revealSelection = false
	-- "Más vendidos" (RebuildTopSellerRows): the rows of the mode, the hidden items as rows, the size of the ranking
	-- (0 means no provider data) and the hidden view.
	local topRows, hiddenTopRows = {}, {}
	local topRankingSize = 0
	local topHidden = false
	-- "Más vendidos" is offered at the player's own house only, and only with sales data (RefreshTopSellersOffered). nil until
	-- the first answer: the tab stays hidden until then.
	local topSellersOffered = nil
	-- "Categorías" is offered unless browse mode has no named item to make a category (ApplyBrowseMode, RenderNav).
	local categoriesOffered = true
	-- The live minimum of each item read in the open house, by item key: the core's one map (Agio.PriceFeed).
	local liveMins = Agio.PriceFeed.Live()
	-- The price refresh of the list on screen (PriceRefresh), created below; nil until then.
	local refresh = nil ---@type AHPriceRefreshRun|nil
	-- Browse mode (Ver subasta, see AHFrame): no auction house is open. The lists read the offline index, the controls that act
	-- on the auction house are hidden and no offer is read (ApplyBrowseMode).
	local browseMode = false

	-- The stored minimum buyout of an item, nil when there is none. While an Auction House is open, it is that house's
	-- quote (PriceEngine.GetHouseQuote): the neutral house's own figures, never the player's house. With no house open,
	-- the player's own house, as before (its latest stored day).
	local function StoredMinPrice(item)
		local copper, _, tag = Agio.PriceEngine.GetReference(item.key or item.id, { house = Agio.AH.GetOpenHouseKey() })
		return tag == "lowest" and copper or nil
	end

	-- The market value of an item (Agio.PriceEngine, the % MKT reference), nil when unknown: never a fallback.
	local function StoredMarket(item)
		local copper, _, tag = Agio.PriceEngine.GetReference(item.key or item.id, { market = true, house = Agio.AH.GetOpenHouseKey() })
		return tag == "typical" and copper or nil
	end

	-- Every row carries its market value from the moment it is built (the % MKT column of every list).
	local function MarkMarket(item)
		item.marketPrice = StoredMarket(item)
		return item
	end

	-- The value the item list sorts by under the order menu. "price" is the minimum the row shows (ListPrices.Shown: the
	-- live minimum, else the stored minimum buyout); no minimum, or a zero one, is no value. "mkt" is the % the row shows
	-- for that minimum over the market value (exact, so the order is the one the column reads). "name" is the folded name.
	-- An item without a value goes last (ItemListSort.SortByOrder).
	local function ItemOrderValue(item)
		if itemOrder == "name" then
			-- The folded name is kept with the name it comes from: a redraw folds none.
			if item.foldedFrom ~= item.name or item.folded == nil then
				item.folded, item.foldedFrom = Agio.ItemMatch.Normalize(item.name), item.name
			end
			return item.folded
		end
		if itemOrder == "mkt" then
			return Agio.MODULES.OfferColumns.PctOf(Agio.MODULES.ListPrices.Shown(item, liveMins), item.marketPrice)
		end
		if itemOrder == "price" then
			local minimum = Agio.MODULES.ListPrices.Shown(item, liveMins)
			if minimum and minimum > 0 then
				return minimum
			end
		end
		return nil
	end

	local DisplayedItems
	do
		-- The last ordered copy of the list: every redraw (a scroll step too) asks for it, and it is ordered again only when a row, a
		-- value or the order changed.
		local displayed = { order = nil, items = {}, values = {}, out = {} }
		DisplayedItems = function()
			local same = displayed.order == itemOrder and #displayed.items == #browseItems
			local holding = refresh ~= nil and refresh.IsRunning()
			local values = {}
			for i = 1, #browseItems do
				local item = browseItems[i]
				values[i] = ItemOrderValue(item) or false
				-- While a price refresh runs the prices change in place; the list is ordered once, when it ends.
				same = same and displayed.items[i] == item and (holding or displayed.values[i] == values[i])
			end
			if not same then
				local items, valueOf = {}, {}
				for i = 1, #browseItems do
					items[i] = browseItems[i]
					valueOf[items[i]] = values[i] or nil
				end
				-- The rows of a page of the house stay together (N.AddPage): a page that comes later never moves a row already seen.
				local out, first = {}, 1
				while first <= #items do
					local last = first
					while last < #items and items[last + 1].listPage == items[first].listPage do
						last = last + 1
					end
					local part = {}
					for i = first, last do
						part[#part + 1] = items[i]
					end
					part = Agio.MODULES.ItemListSort.SortByOrder(part, itemOrder, function(item) return valueOf[item] end)
					for i = 1, #part do
						out[#out + 1] = part[i]
					end
					first = last + 1
				end
				displayed = { order = itemOrder, items = items, values = values, out = out }
			end
			return displayed.out
		end
	end

	local navButtons = {}
	local itemButtons = {}
	local offerRows = {}

	-- The favorite ribbon of the open item's button (Icons.BindFavorite).
	local function SetFavoriteIcon(tex, isFav)
		if not tex then return end
		Agio.Theme.Icons.BindFavorite(tex, isFav)
	end

	local function ItemID(item)
		if type(item) ~= "table" then
			return nil
		end
		local id = tonumber(item.id) or tonumber(item.itemID)
		if not id and type(item.itemKey) == "table" then
			id = tonumber(item.itemKey.itemID)
		end
		return id
	end

	local function IsLocalFavorite(item)
		local id = ItemID(item)
		return (id and Lists and type(Lists.IsFavorite) == "function" and Lists.IsFavorite(id)) or false
	end

	-- Favorite test for a list entry: the mark reads the active Agio store only, so it always agrees with the
	-- Favoritos list. The client's own favorites never turn a star on by themselves.
	local function IsFavoriteEntry(it)
		return IsLocalFavorite(it)
	end

	local function ToggleItemFavorite(item)
		Agio.UI.FavoriteRibbon.Toggle(item)
	end

	-- Left column: Search + the mode switch (Categorías | Más vendidos) + Nav panel + Objetos
	local RenderNav, RenderItems, RenderOffers, ApplyItemOrder, SelectMode, TriggerLiveSearch
	local SetTopHidden
	-- The left column (search, mode tabs, category tree, item list box, splitter, prompt bar) is BuyNavPanel's. It reads
	-- and drives the view only through these accessors.
	local N
	local S = {
		NavMode = function() return navMode end,
		BrowseCount = function() return N.browseLazy and #N.browseLazy.hits or #browseItems end,
		GetCatScroll = function() return catScrollOffset end,
		SetCatScroll = function(v) catScrollOffset = v end,
		GetItemScroll = function() return itemScrollOffset end,
		SetItemScroll = function(v) itemScrollOffset = v end,
		RenderNav = function(skipLayout) if RenderNav then RenderNav(skipLayout) end end,
		RenderItems = function() if RenderItems then RenderItems() end end,
		SetItemOrder = function(key) if ApplyItemOrder then ApplyItemOrder(key) end end,
		SelectMode = function(key) if SelectMode then SelectMode(key) end end,
		TopHidden = function() return topHidden end,
		SetTopHidden = function(hidden) SetTopHidden(hidden) end,
		TopSellersOffered = function() return topSellersOffered end,
		CategoriesOffered = function() return categoriesOffered end,
	}
	N = Agio.UI.BuyNavPanel.Create(root, S)
	local visibleNavRows, visibleItemRows = N.visibleNavRows, N.visibleItemRows
	N.savedItemOrder = itemOrder

	-- The order the list on screen uses: the saved one, and the name order where a category has none saved.
	function N.UseModeOrder()
		itemOrder = (N.savedItemOrder == "" and navMode == "categories") and "name" or N.savedItemOrder
	end
	N.UseModeOrder()

	-- Page header above the left column and the centre (prototype ah.js: the title "Comprar" and the catalogue count). The
	-- window shell draws no header for the Auction House (AHFrame sets header = false), so the Buy view owns it. Its width
	-- follows the columns (LayoutColumns), and the left column and the centre start below it.
	-- One table for the header's parts, so its names do not count against the locals of this function (Lua 5.1 allows 200).
	local page = {}
	page.frame = CreateFrame("Frame", nil, root)
	page.frame:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
	page.frame:EnableMouse(false)
	page.title = Theme.CreateText(page.frame, "h2", "text")
	page.title:SetJustifyH("LEFT")
	page.title:SetWordWrap(false)
	page.sub = Theme.CreateText(page.frame, "body", "dim")
	page.sub:SetJustifyH("LEFT")
	page.sub:SetWordWrap(false)
	-- The title is "Comprar" (or "Precios" while browsing, where no auction house is open); the count is the whole catalogue
	-- (every named item the browse index knows), not the rows the list shows.
	function page.Layout()
		if browseMode then
			Theme.Heading.SetTitle(page.title, function() return Agio.Strings.T("ah", "ah_tab_prices") end)
		else
			Theme.Heading.SetTitle(page.title, function() return Agio.Strings.T("ah", "ah_tab_buy") end)
		end
		Theme.Heading.Place(page.frame, page.title, page.sub, 0)
		local catalog = CatalogIndex()
		page.sub:SetText(Text("buy_catalog_count", catalog and catalog.named or 0))
	end

	-- Center column (prototype ah.js .ah-mid): three blocks stacked 8 px apart. The item header is its own card (48 px); the hint
	-- line (click legend, "Actualizar ofertas") and the Flip summary sit on no card; the offers table is its own card down to the
	-- bottom edge. With no item selected the column is one empty card instead (blocks.ShowEmpty).
	local center = CreateFrame("Frame", nil, root)
	center:SetPoint("TOPLEFT", N.left, "TOPRIGHT", 8, 0)
	center:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -308, 0)
	center:SetClipsChildren(true)

	-- The blocks of the column in one table (blocks.head, blocks.hint, blocks.table, blocks.empty), so the names do not count against the
	-- locals of this function (Lua 5.1 allows 200).
	local blocks = {}
	blocks.head = CreateFrame("Frame", nil, center)
	blocks.head:SetHeight(48)
	blocks.head:SetPoint("TOPLEFT", center, "TOPLEFT", 0, 0)
	blocks.head:SetPoint("TOPRIGHT", center, "TOPRIGHT", 0, 0)
	Theme.Paint(blocks.head, "panel")

	-- The hint line: the click legend on the left, "Actualizar ofertas" on the right, both centred on its 24 px height.
	blocks.hint = CreateFrame("Frame", nil, center)
	blocks.hint:SetHeight(24)
	blocks.hint:SetPoint("TOPLEFT", blocks.head, "BOTTOMLEFT", 0, -8)
	blocks.hint:SetPoint("TOPRIGHT", blocks.head, "BOTTOMRIGHT", 0, -8)

	-- The offers table card: the column header and the rows sit inside it (rows and header are anchored in LayoutOfferArea).
	blocks.table = CreateFrame("Frame", nil, center)
	blocks.table:SetPoint("BOTTOMLEFT", center, "BOTTOMLEFT", 0, 0)
	blocks.table:SetPoint("BOTTOMRIGHT", center, "BOTTOMRIGHT", 0, 0)
	Theme.Paint(blocks.table, "panel")

	-- The empty state of the column (prototype .empty in one card): a cart icon over the caption, as one group in the middle of
	-- the column on both axes (the group's left and right anchors centre it vertically).
	blocks.empty = CreateFrame("Frame", nil, center)
	blocks.empty:SetPoint("TOPLEFT", center, "TOPLEFT", 0, 0)
	blocks.empty:SetPoint("BOTTOMRIGHT", center, "BOTTOMRIGHT", 0, 0)
	Theme.Paint(blocks.empty, "panel")
	blocks.empty:Hide()
	do
		-- The icon is 28 px (prototype .empty svg.i), 8 px above the caption, which is one 18 px line of 13 px text.
		local group = CreateFrame("Frame", nil, blocks.empty)
		group:SetPoint("LEFT", blocks.empty, "LEFT", 20, 0)
		group:SetPoint("RIGHT", blocks.empty, "RIGHT", -20, 0)
		group:SetHeight(28 + 8 + 18)
		local icon = group:CreateTexture(nil, "ARTWORK")
		icon:SetSize(28, 28)
		icon:SetPoint("TOP", group, "TOP", 0, 0)
		Theme.Icons.Bind(icon, "cart", "muted")
		local caption = Theme.CreateText(group, "body", "muted")
		caption:SetPoint("TOPLEFT", group, "TOPLEFT", 0, -(28 + 8))
		caption:SetPoint("TOPRIGHT", group, "TOPRIGHT", 0, -(28 + 8))
		caption:SetHeight(18)
		caption:SetJustifyH("CENTER")
		caption:SetWordWrap(true)
		caption:SetText(Text("buy_pick_item"))
	end

	-- Shows the empty card while no item is selected, else the header, the hint line and the table.
	function blocks.ShowEmpty(empty)
		blocks.empty:SetShown(empty)
		blocks.head:SetShown(not empty)
		blocks.hint:SetShown(not empty)
		blocks.table:SetShown(not empty)
	end

	local centerTop = CreateFrame("Frame", nil, blocks.head)
	centerTop:SetHeight(30)
	centerTop:SetPoint("TOPLEFT", blocks.head, "TOPLEFT", 10, -9)
	centerTop:SetPoint("TOPRIGHT", blocks.head, "TOPRIGHT", -10, -9)

	-- The item's name: the prototype's header name (15 px, weight 600).
	local offersTitle = Theme.CreateText(centerTop, "item_title", "text")
	offersTitle:SetPoint("LEFT", 1, 0)
	offersTitle:SetJustifyH("LEFT")
	offersTitle:SetWordWrap(false)

	-- Only the star, no button chrome (as in the mailbox contact list): filled when the open item is a favorite.
	local favToggleBtn = CreateFrame("Button", nil, centerTop)
	favToggleBtn:SetSize(28, 28)
	favToggleBtn:SetPoint("RIGHT", 0, 0)
	local favToggleTex = favToggleBtn:CreateTexture(nil, "OVERLAY")
	favToggleTex:SetSize(16, 16)
	favToggleTex:SetPoint("CENTER")
	SetFavoriteIcon(favToggleTex, false)

	-- Single quantity field for the whole Buy tab: the row buttons read this field.
	-- Empty/0 buys nothing: a purchase always needs a typed quantity (or the middle-click lot).
	local OnAmountTyped -- defined with the lot batch below
	-- The unit of the field: "units" (MAX) or "stacks" (Stack). The selector beside the field is the one writer of the
	-- ahQtyUnit preference outside the configuration window (see AGENTS.md). In stacks mode the field counts whole stacks
	-- of the selected item's stack size, shown beside it as "× N". Only an item with a quantity field has the selector.
	local function StacksMode()
		return selectedItem ~= nil and BV.QtyUnit(selectedItem) == "stacks"
	end
	-- The field and the pills exist only for a stackable commodity (BV.ShowQuantity). The field is hidden in max mode, which
	-- buys without it; see LayoutCenterTop.
	local function FieldShown()
		return selectedItem ~= nil and BV.ShowQuantity(selectedItem) and BV.QtyUnit(selectedItem) ~= "max"
	end

	-- The same field in every mode: an empty field buys nothing and asks for a quantity.
	local quickQtyBox = Agio.Kit.CreateInlineNumber(centerTop, {
		mode = "integer",
		min = 0,
		-- The prototype's quantity field is 80 px wide (ah.js: .num-like input, width 80).
		minWidth = 80,
		placeholder = Agio.MODULES.BuyValidation.Text("qty_placeholder"),
		onCommit = function()
			OnAmountTyped()
		end,
		onEnter = function(input)
			GameTooltip:SetOwner(input, "ANCHOR_RIGHT")
			GameTooltip:SetText(Text("buy_quantity"), 1, 1, 1)
			GameTooltip:AddLine(StacksMode() and BV.Text("qty_tip_buy_stacks") or BV.Text("qty_tip_buy"), 0.85, 0.85, 0.85, true)
			GameTooltip:AddLine(Agio.MODULES.BuyValidation.Text("qty_tip_zero"), 0.85, 0.85, 0.85, true)
			GameTooltip:Show()
		end,
		onLeave = function()
			GameTooltip:Hide()
		end,
	})

	-- "Cantidad | Max | Stack" (Agio.Kit.CreateSegmented), left of the field. The kit sizes its labels and re-measures them with the
	-- text size. The selector is the only window that writes ahQtyUnit (through SetQtyUnit, never a setting of its own).
	local function SetQtyUnit(key)
		if key ~= "units" and key ~= "max" and key ~= "stacks" then
			return
		end
		if BV.SavedQtyUnit() == key then
			return
		end
		Agio.Config.Set("ahQtyUnit", key)
	end
	local unitSelector = nil
	if Agio.Kit and type(Agio.Kit.CreateSegmented) == "function" then
		unitSelector = Agio.Kit.CreateSegmented(centerTop, {
			height = 28,
			activeKey = BV.SavedQtyUnit(),
			options = {
				{ key = "units", label = BV.Text("qty_unit_units") },
				{ key = "max", label = BV.Text("qty_unit_max") },
				{ key = "stacks", label = BV.Text("qty_unit_stacks") },
			},
			onSelect = SetQtyUnit,
		})
	end
	-- "× N": the stack size of the selected item, beside the field in stacks mode (hidden while the size is unknown).
	local stackSizeLbl = Theme.CreateText(centerTop, "dim", 9)
	stackSizeLbl:Hide()
	-- The title's full text (SetOffersTitle). LayoutCenterTop cuts it to the room the controls leave, so the title never
	-- runs under them at any text size.
	local titleFull = ""

	-- The width the header takes from the right edge up to the title, gaps and the title's left inset (2 px) included.
	-- headerWidthOverride (offline tests and the smoke run, see root:LayoutHeaderForTests) replaces the measured width.
	local headerWidthOverride = nil
	local lastHeader = { used = 0, width = 0, room = nil }
	local function TitleRoom(used)
		local total = headerWidthOverride or centerTop:GetWidth() or 0
		lastHeader.used, lastHeader.width = used, total
		if total <= 0 then
			lastHeader.room = nil
			return nil
		end
		lastHeader.room = total - used
		return total - used
	end

	local function FitOffersTitle(avail)
		if avail and avail > 0 then
			Agio.Theme.Text.Fit(offersTitle, titleFull, avail)
		else
			offersTitle:SetText(titleFull)
		end
	end

	-- The header card holds one line, or two when the column is too narrow for the controls beside the name (.ah-mh wraps):
	-- then the name and its star stand over the controls, which start at the left.
	function blocks.ControlsWidth(pills, field, showSize)
		local w = 0
		if pills and unitSelector then w = w + (unitSelector.frame:GetWidth() or 0) end
		if showSize then w = w + 6 + (Agio.Theme.Text.Measure(stackSizeLbl, 0) or 0) end
		if field then w = w + 6 + (quickQtyBox:GetWidth() or 0) end
		return w
	end

	function blocks.LayoutHeaderInTwoLines(pills, field, showSize)
		favToggleBtn:ClearAllPoints()
		favToggleBtn:SetPoint("RIGHT", centerTop, "RIGHT", 0, 1)
		offersTitle:ClearAllPoints()
		offersTitle:SetPoint("LEFT", 1, 1)
		offersTitle:SetPoint("RIGHT", favToggleBtn, "LEFT", -10, 0)
		FitOffersTitle(TitleRoom(HEAD_STAR + 10))
		local previous = nil
		local function PlaceNext(frame, shown)
			frame:SetShown(shown)
			if not shown then
				return
			end
			frame:ClearAllPoints()
			if previous then
				frame:SetPoint("LEFT", previous, "RIGHT", 6, 0)
			else
				frame:SetPoint("LEFT", centerTop, "BOTTOMLEFT", 0, -(HEAD_LINE_GAP + 14))
			end
			previous = frame
		end
		PlaceNext(quickQtyBox, field)
		if unitSelector then
			PlaceNext(unitSelector.frame, pills)
		end
		PlaceNext(stackSizeLbl, showSize)
	end

	-- Lays the header out from the right, as the prototype reads left to right: the item's name, the star, the field "Cant.",
	-- the "× N" and the unit selector (Cantidad | Max | Stack). Each control anchors to the one on its right, so none overlaps
	-- another; the name takes what is left. In browse mode the star sits in the list (PlaceFavoriteStar) and no control is
	-- placed here.
	local function LayoutCenterTop()
		-- Browse mode buys nothing: the quantity field, its unit selector and the stack size are hidden.
		local pills = not browseMode and (not selectedItem or BV.ShowQuantity(selectedItem))
		local field = not browseMode and (not selectedItem or FieldShown())
		local stacks = StacksMode()
		local size = stacks and BV.StackSize(selectedItem) or nil
		local showSize = not browseMode and stacks and size ~= nil
		local selector = unitSelector and unitSelector.frame or nil
		-- used: the width from the right edge of the header to the name's right edge (the controls, their gaps and the name's
		-- inset).
		local used = 10
		local anchor = nil
		local function Place(frame, gap, width)
			frame:ClearAllPoints()
			if anchor then
				frame:SetPoint("RIGHT", anchor, "LEFT", -gap, 0)
				used = used + gap
			else
				frame:SetPoint("RIGHT", centerTop, "RIGHT", 0, 0)
			end
			used = used + (width or frame:GetWidth() or 0)
			anchor = frame
		end
		if showSize then
			stackSizeLbl:SetText(BV.Text("stack_size_mult", size))
		end
		local controls = blocks.ControlsWidth(pills, field, showSize)
		local total = headerWidthOverride or centerTop:GetWidth() or 0
		local headWraps = not browseMode and controls > 0 and total > 0 and 10 + HEAD_STAR + 10 + controls > total
		blocks.head:SetHeight(headWraps and HEAD_TWO_H or HEAD_ONE_H)
		if headWraps then
			blocks.LayoutHeaderInTwoLines(pills, field, showSize)
			return
		end
		if selector then
			selector:SetShown(pills)
			if pills then
				Place(selector, 0)
			end
		end
		if showSize then
			stackSizeLbl:Show()
			Place(stackSizeLbl, 6, Agio.Theme.Text.Measure(stackSizeLbl, 0) or 0)
		else
			stackSizeLbl:Hide()
		end
		if field then
			quickQtyBox:Show()
			Place(quickQtyBox, 6)
		else
			quickQtyBox:Hide()
		end
		if not browseMode then
			Place(favToggleBtn, 10, 28)
		end
		offersTitle:ClearAllPoints()
		offersTitle:SetPoint("LEFT", 1, 0)
		if anchor then
			offersTitle:SetPoint("RIGHT", anchor, "LEFT", -8, 0)
		else
			offersTitle:SetPoint("RIGHT", centerTop, "RIGHT", -2, 0)
		end
		FitOffersTitle(TitleRoom(used))
	end

	--- The title of the offers column (an item's name, or the prompt to pick one): kept in full and fitted by LayoutCenterTop.
	local function SetOffersTitle(text)
		titleFull = tostring(text or "")
		LayoutCenterTop()
	end

	LayoutCenterTop()
	centerTop:SetScript("OnSizeChanged", LayoutCenterTop)
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(LayoutCenterTop)
	end
	-- The accent of the offer rows, the item rows and the navigation rows is read at each draw: a palette change draws them
	-- again, so an open window takes the new accent at once.
	if Theme.OnChange then
		Theme.OnChange(function()
			page.Layout()
			LayoutCenterTop()
			if RenderNav then RenderNav(true) end
			if RenderItems then RenderItems() end
			if RenderOffers then RenderOffers() end
		end)
	end

	-- Integrated Flip Radar bar: a single line (the buy button is the row's own Comprar, like the primary click)
	local flipBar = CreateFrame("Frame", nil, center)
	flipBar:SetHeight(22)
	flipBar:SetPoint("TOPLEFT", blocks.hint, "BOTTOMLEFT", 0, -8)
	flipBar:SetPoint("TOPRIGHT", blocks.hint, "BOTTOMRIGHT", 0, -8)
	flipBar:SetClipsChildren(true)
	local flipBg = flipBar:CreateTexture(nil, "BACKGROUND", nil, -1)
	flipBg:SetAllPoints()
	Agio.Theme.Color(flipBg, "fill", 0.047, 0.824, 0.616, 0.13)
	local flipBorderTop = flipBar:CreateTexture(nil, "OVERLAY")
	flipBorderTop:SetHeight(1)
	flipBorderTop:SetPoint("TOPLEFT")
	flipBorderTop:SetPoint("TOPRIGHT")
	Agio.Theme.Color(flipBorderTop, "line", 0.047, 0.824, 0.616, 0.85)
	flipBar:Hide()

	-- Informational advisor of the lot batch: one compact line (green units, stacks, spend and
	-- estimated profit). No buttons live here; the purchase is the row Comprar and the wheel toggles
	-- the batch.
	local flipSummary = Theme.CreateText(flipBar, "text", 10)
	flipSummary:SetPoint("LEFT", 8, 0)
	flipSummary:SetPoint("RIGHT", flipBar, "RIGHT", -8, 0)
	flipSummary:SetJustifyH("LEFT")
	flipSummary:SetWordWrap(false)

	-- Click legend: small and grey, top left above the Flip bar, always visible (even with nothing selected).
	local flipLegend = Theme.CreateText(blocks.hint, "muted", 10)
	flipLegend:SetPoint("LEFT", blocks.hint, "LEFT", 0, 0)
	flipLegend:SetJustifyH("LEFT")
	flipLegend:SetWordWrap(true)
	flipLegend:SetSpacing(LEGEND_LINE - 11)
	flipLegend:SetText(Text("buy_legend"))

	-- "Actualizar ofertas" (prototype ah.js): above the offers table, on the click-legend line, right aligned with the
	-- table. It reloads only the selected item's offers through the same refresh service as the R key (R key hint on the
	-- button); the title bar has no R button. When the offers are stale the button blinks in the theme's red.
	---@class AgioBuyOffersRefreshButton: Button
	---@field _label FontString
	---@field _icon Texture
	---@field _keyBadge Frame
	---@field _keyText FontString
	---@field _tooltip string
	local offersRefreshBtn = CreateFrame("Button", nil, blocks.hint) --[[@as AgioBuyOffersRefreshButton]]
	offersRefreshBtn:SetHeight(24)
	offersRefreshBtn:SetPoint("RIGHT", blocks.hint, "RIGHT", 0, 0)
	offersRefreshBtn:RegisterForClicks("LeftButtonUp")
	offersRefreshBtn._tooltip = Text("offers_refresh_tip")
	offersRefreshBtn._icon = offersRefreshBtn:CreateTexture(nil, "ARTWORK")
	offersRefreshBtn._icon:SetSize(14, 14)
	offersRefreshBtn._icon:SetPoint("LEFT", offersRefreshBtn, "LEFT", 8, 0)
	offersRefreshBtn._label = Theme.CreateText(offersRefreshBtn, "small", "text")
	offersRefreshBtn._label:SetPoint("LEFT", offersRefreshBtn._icon, "RIGHT", 6, 0)
	offersRefreshBtn._label:SetText(Text("offers_refresh"))
	local keyBadge = CreateFrame("Frame", nil, offersRefreshBtn)
	keyBadge:SetSize(18, 15)
	keyBadge:SetPoint("RIGHT", offersRefreshBtn, "RIGHT", -8, 0)
	Theme.Paint(keyBadge, "chip", { active = false })
	local keyText = Theme.CreateText(keyBadge, "small", "muted")
	keyText:SetPoint("CENTER")
	keyText:SetText("R")
	offersRefreshBtn._keyBadge = keyBadge
	offersRefreshBtn._keyText = keyText
	local refreshHover = false
	local function LayoutOffersRefreshButton()
		offersRefreshBtn:SetWidth(8 + 14 + 6 + (Theme.MeasureText(offersRefreshBtn._label, 0) or 0) + 6 + 18 + 8)
	end
	local function PaintOffersRefreshButton()
		Theme.Paint(offersRefreshBtn, "button.small", { hover = refreshHover })
		Theme.Icons.Bind(offersRefreshBtn._icon, "refresh", "text")
	end
	LayoutOffersRefreshButton()
	PaintOffersRefreshButton()
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(LayoutOffersRefreshButton)
	end
	offersRefreshBtn:SetScript("OnEnter", function()
		refreshHover = true
		PaintOffersRefreshButton()
		local tt = _G.GameTooltip
		if tt and type(tt.SetOwner) == "function" then
			tt:SetOwner(offersRefreshBtn, "ANCHOR_RIGHT")
			tt:SetText(offersRefreshBtn._tooltip)
			if tt.Show then
				tt:Show()
			end
		end
	end)
	offersRefreshBtn:SetScript("OnLeave", function()
		refreshHover = false
		PaintOffersRefreshButton()
		local tt = _G.GameTooltip
		if tt and type(tt.Hide) == "function" then
			tt:Hide()
		end
	end)
	offersRefreshBtn:SetScript("OnClick", function()
		local Refresh = Agio.AH and Agio.AH.Refresh
		if Refresh and type(Refresh.RequestRefresh) == "function" then
			Refresh.RequestRefresh(Agio.Enums.RefreshSource.BUTTON)
		else
			Agio.Log("warn", "ah.buy", "offers_refresh.missing", "The offers refresh service is not loaded")
		end
	end)
	-- The legend takes the room the button leaves and wraps (.ah-lgrow); the line grows with it.
	function blocks.LayoutHint()
		local room = (blocks.hint:GetWidth() or 0) - (offersRefreshBtn:GetWidth() or 0) - 10
		if room <= 0 then
			return
		end
		flipLegend:SetWidth(room)
		local lines = math.max(1, math.floor((flipLegend:GetStringHeight() or 0) / LEGEND_LINE + 0.5))
		blocks.hint:SetHeight(math.max(24, lines * LEGEND_LINE + 6))
	end
	blocks.hint:SetScript("OnSizeChanged", blocks.LayoutHint)
	blocks.LayoutHint()
	local offersStale = false
	--- Marks the offers list stale: the offers refresh button blinks until the list is current again.
	---@param stale boolean
	function root:SetOffersStale(stale)
		stale = stale == true
		if stale == offersStale then
			return
		end
		offersStale = stale
		if stale then
			Agio.Motion.Blink(offersRefreshBtn, Theme.Token("bad"))
		else
			Agio.Motion.StopBlink(offersRefreshBtn)
		end
	end
	---@return boolean
	function root:IsOffersStale()
		return offersStale
	end
	---@return AgioBuyOffersRefreshButton
	function root:OffersRefreshButtonForTests()
		return offersRefreshBtn
	end

	-- The quantity is typed in the single "Quantity" field above.
	local flipQtyInput = quickQtyBox

	-- Visual highlight: left click paints one row blue; middle-click paints the accumulated
	-- range emerald. These are visual only and never replace the "Cantidad" field on left click.
	local ROW_COLOR_SELECT = { 0.20, 0.48, 0.95 }
	local ROW_COLOR_LOT = { 0.047, 0.824, 0.616 }
	local leftHighlight = nil
	local lotBatch = nil -- { last = index, targetPrice = P, itemKey = key, single = true for a single-auction row } built by the wheel only
	-- Single-auction batch (owner rule, docs/spec/03): the copy of the auction a row's Comprar quoted (by the row's key), and the
	-- pieces bought per auctionID since the last answer of the search.
	-- (Kept in `blocks`: this function is at the limit of 200 locals.)
	-- `gone`: the auctions of the selected item bought whole from the batch; they never come back in a later answer.
	-- `kept`: the item id of the purchase that left the list current by itself, so its AH_PURCHASE_SUCCEEDED asks no reload.
	blocks.singleBatch = { picks = {}, bought = {}, gone = {}, kept = nil }

	-- Forward declarations. These are used by handlers created above their definitions;
	-- without them Lua resolves the name as a global (nil) and the click errors out.
	local SelectItem
	local AhToast

	local function RowSelectionModule()
		return Agio.MODULES and Agio.MODULES.RowSelection or nil
	end

	local function OfferIndex(offers, offer)
		local RS = RowSelectionModule()
		if RS and type(RS.IndexOf) == "function" then
			return RS.IndexOf(offers, offer)
		end
		for i = 1, #(offers or {}) do
			if offers[i] == offer then
				return i
			end
		end
		return 0
	end

	-- Last row of the GANANCIA column: the middle-click target row of the active profit batch. Rows below it,
	-- and every row without a batch, leave the profit cell empty (the primary click only highlights).
	local function ProfitLastRow(offers, targetIndex)
		local RS = RowSelectionModule()
		if RS and type(RS.ProfitLimit) == "function" then
			return RS.ProfitLimit(offers, targetIndex, nil)
		end
		return 0
	end

	local function ClearHighlights()
		leftHighlight = nil
		lotBatch = nil
	end

	-- The active profit Max batch, re-evaluated against the current offers. The core AH cut helper
	-- (BuyLot.NetAfterCut -> Agio.CalcAHNet) owns P_net: 5 % faction, 15 % neutral.
	local function CurrentBatch()
		if not lotBatch or not selectedItem then
			return nil
		end
		if lotBatch.itemKey ~= selectedItem.key then
			return nil
		end
		local offers = selectedItem.offers or {}
		local include = nil
		if lotBatch.single then
			-- A single-auction batch greens only the rows a purchase may pick (owner rule, docs/spec/03).
			local target = offers[lotBatch.last]
			include = function(index)
				return Agio.MODULES.BuyLot.IsBatchEligible(offers[index], target)
			end
		end
		return Agio.MODULES.BuyLot.ProfitBatch(offers, lotBatch.last, include)
	end

	-- The number a lot batch puts in the quantity field, in the field's unit: its units, or in stacks mode its whole stacks
	-- (BuyLot.StacksOf). nil in stacks mode while the stack size is unknown.
	local function FieldValueOf(batch)
		if not StacksMode() then
			return batch.units
		end
		local size = BV.StackSize(selectedItem)
		if not size then
			return nil
		end
		return Agio.MODULES.BuyLot.StacksOf(batch.units, size)
	end

	-- Middle click only, in every mode: fills Cantidad with the rows that are truly profitable after
	-- the AH cut, from row 1 down to row N. A second wheel click on the same target clears it.
	local function ToggleLotRange(offer)
		if N.tourProbe and N.tourProbe.active and not N.tourProbe.internalMark then
			N.CancelTourProbe("player_action")
		end
		if not selectedItem then
			return
		end
		-- A single-auction row (a non-stackable item, or an item auction of an unknown stack size) has no quantity field: its batch
		-- greens the rows and writes nothing (owner rule, docs/spec/03 "Single-auction batch").
		local single = BV.IsSingleAuctionRow(selectedItem, offer)
		if not single and not BV.ShowQuantity(selectedItem) then
			return
		end
		local offers = selectedItem.offers or {}
		local idx = OfferIndex(offers, offer)
		if idx <= 0 then
			return
		end
		local price = math.floor(tonumber(offer.unitPrice or offer.price) or 0)
		if single then
			-- Every auction at the clicked price is the target: a middle click on any of them clears the batch.
			if lotBatch and lotBatch.single and lotBatch.itemKey == selectedItem.key and lotBatch.group[idx] then
				lotBatch = nil
				return
			end
			local last, group = Agio.MODULES.BuyLot.TargetGroup(offers, price, offer.variant)
			if last <= 0 then
				return
			end
			lotBatch = { last = last, group = group, variant = offer.variant, targetPrice = price, itemKey = selectedItem.key,
				single = true }
			return
		end
		if lotBatch and lotBatch.last == idx and lotBatch.targetPrice == price then
			local value = FieldValueOf(Agio.MODULES.BuyLot.ProfitBatch(offers, idx))
			if value and value > 0 and flipQtyInput:GetValue() == value then
				flipQtyInput:SetValue(0)
			end
			lotBatch = nil
			return
		end
		local batch = Agio.MODULES.BuyLot.ProfitBatch(offers, idx)
		local value = FieldValueOf(batch)
		if value == nil then
			-- Stacks mode and the stack size is not known yet: the lot cannot be counted in stacks, so nothing is filled.
			lotBatch = nil
			AhToast(BV.Text("toast_stack_unknown"), "warn")
			return
		end
		lotBatch = { last = idx, targetPrice = price, itemKey = selectedItem.key }
		-- lastValue: the number the batch wrote in the field, in the field's unit (units, or stacks in stacks mode).
		lotBatch.lastValue = value
		flipQtyInput:SetValue(value)
	end

	-- The warning of a quote, for the end of its line: the price over the player's limit first, else the wallet share. nil when
	-- none applies. The purchase checks the same two things in the same order (BuyPolicy). It never blocks the purchase.
	local function QuoteWarning(qty, cost)
		if not selectedItem then
			return nil
		end
		local Lot = Agio.MODULES.BuyLot
		return Agio.MODULES.BuyCoordinator.PriceWarning(selectedItem, nil, qty, cost)
			or (Lot.ExceedsWalletShare(cost, Agio.Money.PlayerCopper()) and Lot.WalletWarningText()) or nil
	end

	-- Advisor summary of the green batch only: units, stacks, spend and estimated net profit.
	-- Returns the line and whether a warning applies (the bar turns red with it).
	local function LotSummary()
		local batch = CurrentBatch()
		if not batch or batch.targetPrice <= 0 then
			return nil, false
		end
		if batch.units <= 0 then
			return string.format(
				Text("buy_goblin_no_margin"),
				Agio.Money.FormatCompact(batch.netTarget)
			), false
		end
		local warning = QuoteWarning(batch.units, batch.cost)
		-- The counts are singular for one, as the repo writes its counts: one key per form, chosen here.
		local CountText = Agio.MODULES.BuyLot.CountText
		local units = CountText(Text("buy_goblin_units_one"), Text("buy_goblin_units_many"), batch.units)
		local batches = CountText(Text("buy_goblin_batches_one"), Text("buy_goblin_batches_many"), batch.stacks)
		local text = string.format(
			Text("buy_goblin_summary"),
			units,
			batches,
			Agio.Money.FormatCompact(batch.cost),
			Agio.Money.FormatCompact(batch.profit)
		)
		return text .. (warning or ""), warning ~= nil
	end

	-- Informational quote for the left-clicked row when no middle-click FLIP batch is active.
	local function SelectionSummary()
		if not (selectedItem and leftHighlight) then
			return nil, false
		end
		local offers = selectedItem.offers or {}
		local offer = leftHighlight
		local unit = BV.QtyUnit(selectedItem)
		-- The quote is what the row's Comprar buys (BV.ClickQuote): one listing per click in stacks mode, not the plan total.
		local typed = flipQtyInput and flipQtyInput:GetValue() or 0
		local wanted = typed > 0 and tostring(typed) or ""
		local ceiling = math.floor(tonumber(offer.unitPrice or offer.price) or 0)
		local qty, cost = BV.ClickQuote(selectedItem, offer, offers, wanted, unit, ceiling)
		if not qty or qty <= 0 then
			return nil, false
		end
		local warning = QuoteWarning(qty, cost)
		-- A quote with a quantity always has a cost (ClickQuote); the guard only narrows the type for the language server.
		local text = string.format(Text("buy_row_quote"), qty, Agio.Money.FormatCompact(cost or 0))
		return text .. (warning or ""), warning ~= nil
	end

	-- The field is the only quantity. Empty/0 buys nothing. A value typed by hand (committed
	-- with Enter or when the field loses focus) clears the green batch but never changes the preference.
	OnAmountTyped = function()
		if lotBatch then
			lotBatch = nil
			RenderOffers()
		elseif leftHighlight then
			RenderOffers()
		end
	end

	-- The most the quantity field holds: the units on sale for the selected item, or in stacks mode the stacks that make them
	-- (the last one may be partial). While the offers are not read yet, the client's safe limit (Money.MAX_COPPER) holds the
	-- field, so typing is never blocked before the answer. Synced on every offers render and before the field is set.
	-- (A blocks member, not a local: this function is at the limit of 200 locals.)
	function blocks.SyncQtyMax()
		local offers = selectedItem and selectedItem.offers or nil
		if type(offers) ~= "table" or #offers == 0 then
			quickQtyBox:SetMax(Agio.Money.MAX_COPPER)
			return
		end
		local units = 0
		for i = 1, #offers do
			units = units + math.max(0, math.floor(tonumber(offers[i].qty) or 0))
		end
		local size = StacksMode() and BV.StackSize(selectedItem) or nil
		quickQtyBox:SetMax((size and size > 0) and math.ceil(units / size) or units)
	end

	-- An item of a materials search carries the units its search asked for (`wantedQty`): selecting it leaves the field ready
	-- in units with that number, clamped to the units on sale once the offers arrive (SyncQtyMax).
	function blocks.ApplyWantedQty(item)
		local wanted = item and math.floor(tonumber(item.wantedQty) or 0) or 0
		if wanted <= 0 then
			return
		end
		SetQtyUnit("units")
		blocks.SyncQtyMax()
		flipQtyInput:SetValue(wanted)
		Agio.Log("info", "ah.buy", "reagent_search.quantity", "The quantity field holds the units the materials search asked for", {
			itemID = item.id, qty = wanted,
		})
	end

	local function ResetAmountToDefault()
		if not flipQtyInput then return end
		flipQtyInput:SetValue(StacksMode() and 1 or 0)
		flipQtyInput:ClearFocus()
	end

	-- The column header row of the prototype's table (28 px): the labels are muted, 11 px at the default text offset.
	local colHdr = CreateFrame("Frame", nil, blocks.table)
	colHdr:SetHeight(28)
	colHdr:SetClipsChildren(true)
	Theme.Paint(colHdr, "table.header")

	local headerLabels = {}
	local headerHits = {} -- the hover frames of the header cells (OfferColumns.PlaceHeaderHit)

	-- The rows sit on the card, as in the prototype: no frame of their own (the row stripes and the highlight draw the rows).
	local rowsBox = CreateFrame("Frame", nil, blocks.table)
	rowsBox:SetClipsChildren(true)
	rowsBox:EnableMouseWheel(true)
	-- The grid's note for the selected item with no offers ("nobody sells", "did not answer"): SetOfferNote and SyncOfferNote.
	blocks.note = Theme.CreateText(rowsBox, "body", "muted")
	blocks.note:SetPoint("LEFT", rowsBox, "LEFT", 12, 0)
	blocks.note:SetPoint("RIGHT", rowsBox, "RIGHT", -12, 0)
	blocks.note:SetJustifyH("CENTER")
	blocks.note:SetWordWrap(true)
	blocks.note:Hide()

	local offersScrollBar = Agio.UI and Agio.UI.CreateSlimScrollBar and Agio.UI.CreateSlimScrollBar(rowsBox, {
		width = OFFER_SCROLL_W,
		onScroll = function(offset)
			local nextOff = math.floor((offset or 0) + 0.5)
			if nextOff ~= offerScrollOffset then
				offerScrollOffset = nextOff
				if RenderOffers then RenderOffers() end
			end
		end,
	})
	---@cast offersScrollBar AgioSlimScrollBar|nil
	if offersScrollBar then
		offersScrollBar:SetPoint("TOPRIGHT", rowsBox, "TOPRIGHT", 0, 0)
		offersScrollBar:SetPoint("BOTTOMRIGHT", rowsBox, "BOTTOMRIGHT", 0, 0)
		offersScrollBar:SetFrameLevel(rowsBox:GetFrameLevel() + 5)
	end


	-- Delegates loading indicator to AHFrame's bottom status bar (never overlays the offers grid)
	local loadingSeq = 0
	-- `current` and `max` (optional) draw a filling bar with the text (the price refresh's progress).
	local function EmitLoading(active, text, current, max)
		N.loadingLabelOn = active == true
		if Agio.UI and Agio.UI.AHFrame and type(Agio.UI.AHFrame.SetLoading) == "function" then
			Agio.UI.AHFrame.SetLoading(active == true, text, current, max)
		elseif Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("AH_LOADING_STATE", active == true, text, current, max)
		end
	end

	-- The bar of the price refresh while it runs: "Actualizando precios 12/50" with its filling bar.
	local function EmitRefreshProgress()
		if not refresh then return end
		local done, total = refresh.Progress()
		EmitLoading(true, Text("refresh_progress", done, total), done, total)
	end

	local function HideLoading()
		loadingSeq = loadingSeq + 1
		-- A search answer ends its own loading label, not the price refresh's bar while the refresh still runs.
		if refresh and refresh.IsRunning() then
			EmitRefreshProgress()
			return
		end
		EmitLoading(false, nil)
		-- The loading rows of the list end with the label, except the ones of a list still on its way.
		if not N.IsListLoading(#browseItems) then
			N.SetItemsLoading(false)
		end
	end

	local function ShowLoading(labelText)
		loadingSeq = loadingSeq + 1
		local mySeq = loadingSeq
		EmitLoading(true, labelText or Text("ah_loading"))
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(4.0, function()
				if mySeq == loadingSeq then
					HideLoading()
				end
			end)
		end
	end

	-- The grid's note of the selected item while it has no offers. nil clears it. The note shows only for the item it was set for.
	N.syncOfferNote = function(count)
		local show = count == 0 and blocks.noteText ~= nil and selectedItem ~= nil and blocks.noteKey == selectedItem.key
		blocks.note:SetShown(show)
		if show then
			blocks.note:SetText(blocks.noteText)
		end
	end

	N.setOfferNote = function(text)
		blocks.noteKey = text and selectedItem and selectedItem.key or nil
		blocks.noteText = text
		N.syncOfferNote(selectedItem and selectedItem.offers and #selectedItem.offers or 0)
	end

	-- The tag of the reference shown in the market column ("typical" or "lowest"), set by the refresh.

		-- Horizontal scroll of the offer columns: the first column stays pinned, the others move inside a clipped view,
		-- in the header and in every row. The buy button of a row is the last of those columns.
		local offerHScroll = 0
		local offerRowsBottom = 1
		local offerHBar = nil
		local offerHeaderView = CreateFrame("Frame", nil, colHdr)
		offerHeaderView:SetClipsChildren(true)
		-- The header slot of the buy column has no text; it scrolls with the other header labels.
		local offerBuyHead = Theme.CreateText(offerHeaderView, "colhead")
		local measureOfferHead = Theme.CreateText(colHdr, "colhead")
		measureOfferHead:Hide()

		-- Width of a text on one line (the client measures it; the stub client has no measure: 0).
		local function OfferTextWidth(fs)
			local w = fs.GetStringWidth and fs:GetStringWidth() or nil
			return tonumber(w) or 0
		end

		-- Natural width of one offer column: its header and the texts of the rows that are rendered.
		local function MeasureOfferColumn(index, _, label)
			measureOfferHead:SetWordWrap(false)
			measureOfferHead:SetText(label or "")
			local maxW = OfferTextWidth(measureOfferHead)
			for i = 1, #offerRows do
				local cell = offerRows[i]._cells and offerRows[i]._cells[index]
				local cellW = cell and OfferTextWidth(cell) or 0
				if cellW > maxW then maxW = cellW end
			end
			return maxW
		end

		local function LayoutOfferColumns()
			local totalOffers = (selectedItem and selectedItem.offers) and #selectedItem.offers or 0
			local hasScroll = offersScrollBar and (totalOffers > visibleOfferRows)
			-- The rows are as wide as the box; the scroll bar takes its right edge.
			local w = math.max(120, (rowsBox:GetWidth() or 460) - (hasScroll and OFFER_SCROLL_W or 0))
			-- The buy column follows the plain buy label at the current text scale (OfferGrid.BuyWidth): the layout never moves
			-- when the label of a button switches.
			local buyW = Agio.UI.OfferGrid.BuyWidth(0)
			local grid = OfferColumns.ComputeGridLayout(w, MeasureOfferColumn, buyW)
			local layout, plan = grid.layout, grid.plan
			GridHScroll.Report("buyOffers", plan)
			offerHScroll = GridHScroll.ClampOffset(offerHScroll, plan.maxOffset)
			if offerHBar then
				offerHBar:SetRange(grid.scrollW, plan.viewW)
				offerHBar:SetOffset(offerHScroll, true)
				offerHBar:SetShown(not plan.fits)
			end
			-- The rows stop above the bar while the columns scroll.
			offerRowsBottom = plan.fits and 1 or (1 + GridHScroll.BAR_H)
			rowsBox:SetPoint("BOTTOMRIGHT", blocks.table, "BOTTOMRIGHT", -1, offerRowsBottom)

			offerHeaderView:ClearAllPoints()
			offerHeaderView:SetPoint("TOPLEFT", colHdr, "TOPLEFT", grid.viewLeft, 0)
			offerHeaderView:SetPoint("BOTTOMRIGHT", colHdr, "BOTTOMRIGHT", -grid.rightPad, 0)

			for i = 1, #headerLabels do
				headerLabels[i]:Hide()
			end
			for i = 1, #headerHits do
				headerHits[i]:Hide()
			end
			for i = 1, #layout do
				local c = layout[i]
				local fs = headerLabels[i]
				if not fs then
					fs = Theme.CreateText(i == 1 and colHdr or offerHeaderView, "colhead")
					fs:SetWordWrap(false)
					headerLabels[i] = fs
				end
				fs:ClearAllPoints()
				if i == 1 then
					fs:SetPoint("LEFT", colHdr, "LEFT", c.x, 0)
				else
					fs:SetPoint("LEFT", offerHeaderView, "LEFT", GridHScroll.CellX(c.x, grid.viewLeft, offerHScroll), 0)
				end
				fs:SetWidth(c.width)
				Agio.Theme.Text.SetAlign(fs, c.align)
				fs:SetText(c.label)
				fs:Show()
				OfferColumns.PlaceHeaderHit(headerHits, i, i == 1 and colHdr or offerHeaderView, fs, c.key)
			end

			offerBuyHead:ClearAllPoints()
			offerBuyHead:SetPoint("LEFT", offerHeaderView, "LEFT", GridHScroll.CellX(grid.actionX, grid.viewLeft, offerHScroll), 0)
			offerBuyHead:SetWidth(buyW)

			for i = 1, #offerRows do
				local row = offerRows[i]
				row._buy:ClearAllPoints()
				row._buy:SetPoint("LEFT", row._view, "LEFT", GridHScroll.CellX(grid.actionX, grid.viewLeft, offerHScroll), 1)
				row._view:ClearAllPoints()
				row._view:SetPoint("TOPLEFT", row, "TOPLEFT", grid.viewLeft, 0)
				row._view:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -grid.rightPad, 0)
				row._cells = row._cells or {}
				for j = 1, #row._cells do
					row._cells[j]:Hide()
				end
				for j = 1, #layout do
					local c = layout[j]
					local cell = row._cells[j]
					if not cell then
						cell = Theme.CreateText(j == 1 and row or row._view, "text", 12)
						cell:SetWordWrap(false)
						row._cells[j] = cell
					end
					cell:ClearAllPoints()
					if j == 1 then
						cell:SetPoint("LEFT", row, "LEFT", c.x, -1)
					else
						cell:SetPoint("LEFT", row._view, "LEFT", GridHScroll.CellX(c.x, grid.viewLeft, offerHScroll), -1)
					end
					cell:SetWidth(c.width)
					Agio.Theme.Text.SetAlign(cell, c.align)
					cell:Show()
				end
			end
		end

		-- The bar under the offer rows: shown only while the columns are wider than the grid.
		offerHBar = GridHScroll.CreateBar(blocks.table, {
			onScroll = function(off)
				offerHScroll = off
				LayoutOfferColumns()
			end,
		})
		offerHBar:SetPoint("BOTTOMLEFT", blocks.table, "BOTTOMLEFT", 1, 1)
		offerHBar:SetPoint("BOTTOMRIGHT", blocks.table, "BOTTOMRIGHT", -1, 1)
		if Theme.OnFontsChanged then
			Theme.OnFontsChanged(function()
				if rowsBox:IsShown() then LayoutOfferColumns() end
			end)
		end
	rowsBox:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(rowsBox, "buy.offers", function()
			local nextVis = math.max(1, math.floor((rowsBox:GetHeight() or 280) / OFFER_ROW_H))
			local changed = (nextVis ~= visibleOfferRows)
			visibleOfferRows = nextVis
			LayoutOfferColumns()
			if changed and RenderOffers then
				RenderOffers()
			end
		end)
	end)
	rowsBox:SetScript("OnMouseWheel", function(_, delta)
		-- Shift + wheel scrolls the offer columns horizontally, the wheel alone the offers.
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			if offerHBar then offerHBar:SetOffset(offerHBar:GetOffset() - (delta * GridHScroll.WHEEL_STEP)) end
			return
		end
		if not selectedItem or not selectedItem.offers then return end
		local maxOff = math.max(0, #selectedItem.offers - visibleOfferRows)
		local nextOff = math.max(0, math.min(maxOff, offerScrollOffset - delta))
		if nextOff ~= offerScrollOffset then
			offerScrollOffset = nextOff
			if RenderOffers then RenderOffers() end
		end
	end)

	-- The column below the header card: the hint row, the summary bar when a batch is shown (8 px under the hint row), then the
	-- offers table card (8 px under the last block). Inside the card: the column header (28 px) and the rows, 1 px in.
	local function LayoutOfferArea(hasFlip)
		flipBar:ClearAllPoints()
		blocks.table:ClearAllPoints()
		colHdr:ClearAllPoints()
		rowsBox:ClearAllPoints()
		if hasFlip then
			flipBar:SetPoint("TOPLEFT", blocks.hint, "BOTTOMLEFT", 0, -8)
			flipBar:SetPoint("TOPRIGHT", blocks.hint, "BOTTOMRIGHT", 0, -8)
			flipBar:Show()
			blocks.table:SetPoint("TOPLEFT", flipBar, "BOTTOMLEFT", 0, -8)
			blocks.table:SetPoint("TOPRIGHT", flipBar, "BOTTOMRIGHT", 0, -8)
		else
			flipBar:Hide()
			blocks.table:SetPoint("TOPLEFT", blocks.hint, "BOTTOMLEFT", 0, -8)
			blocks.table:SetPoint("TOPRIGHT", blocks.hint, "BOTTOMRIGHT", 0, -8)
		end
		blocks.table:SetPoint("BOTTOMLEFT", center, "BOTTOMLEFT", 0, 0)
		blocks.table:SetPoint("BOTTOMRIGHT", center, "BOTTOMRIGHT", 0, 0)
		colHdr:SetPoint("TOPLEFT", blocks.table, "TOPLEFT", 1, -1)
		colHdr:SetPoint("TOPRIGHT", blocks.table, "TOPRIGHT", -1, -1)
		rowsBox:SetPoint("TOPLEFT", blocks.table, "TOPLEFT", 1, -29)
		rowsBox:SetPoint("BOTTOMRIGHT", blocks.table, "BOTTOMRIGHT", -1, offerRowsBottom)
	end

	local function GetSearchText()
		return tostring(N.searchBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
	end

	-- A refused quantity is nothing bought. Ask Mode's three quantity refusals are modals; every other one is a toast.
	local ASK_QTY_MODALS = { qty_required = true, qty_zero = true, no_offers = true }
	local function ShowQuantityRefusal(key, quick)
		if quick ~= true and ASK_QTY_MODALS[key] then
			if Agio.Kit and type(Agio.Kit.ShowRefusalModal) == "function" then
				Agio.Kit.ShowRefusalModal(key)
			end
			return
		end
		if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
			Agio.Kit.ShowRefusal(key)
		end
	end
	-- One list row of an item by its id (the Favoritos list and the browse index): the stored latest price, the name and the icon
	-- from the client's cache, and the item's market value. nil when the id is not a positive item id. Reads only: it requests nothing.
	local function LocalItemRow(id)
		if not (id and id > 0) then
			return nil
		end
		local itemKey = Agio.AH.Api.MakeItemKey and Agio.AH.Api.MakeItemKey(id, 0, 0)
			or { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
		local canonKey = "i:" .. tostring(id)
		local name, quality, icon
		if Agio.Client.Has("GetItemInfo") then
			local ok, n, _, q, _, _, _, _, _, _, ic = Agio.SafeCall("ah.buy", "fav.getItemInfo", Agio.Client.GetItemInfo, id)
			if ok and type(n) == "string" and n ~= "" then
				name, quality, icon = n, q, ic
			end
		end
		if not icon and Agio.Client.Has("GetItemInfoInstant") then
			-- Instant data is always available, even when the item is not cached yet.
			local okI, instIcon = Agio.SafeCall("ah.buy", "fav.iconInstant", function()
				return select(5, Agio.Client.GetItemInfoInstant(id))
			end)
			if okI and type(instIcon) == "number" and instIcon ~= 0 then
				icon = instIcon
			end
		end
		if not name and Agio.ItemKey and Agio.ItemKey.GetName then
			name = Agio.ItemKey.GetName(canonKey)
		end
		-- minPrice is the stored minimum buyout only: the market reference is never used as a minimum.
		local refCopper, _, refTag = Agio.PriceEngine.GetReference(canonKey, { house = Agio.AH.GetOpenHouseKey() })
		local minP = (refTag == "lowest" and refCopper) or 0
		local entry = {
			id = id,
			key = canonKey,
			itemKey = itemKey,
			name = name or ("Objeto #" .. tostring(id)),
			quality = tonumber(quality) or 1,
			icon = (icon and icon ~= 0) and icon or 134400,
			minPrice = minP,
			totalQuantity = 0,
			pendingInfo = (name == nil or name:match("^Objeto #%d+$") ~= nil),
			maxStack = Agio.ItemInfo and Agio.ItemInfo.Resolve(id),
			link = Agio.AH.Api.GetItemLink and Agio.AH.Api.GetItemLink(id),
		}
		if Agio.Contracts and Agio.Contracts.MakeItem then
			entry = Agio.Contracts.MakeItem(entry)
		end
		return MarkMarket(entry)
	end

	-- A row of a browse list needs its name: the stored one (ItemInfo.Name: the catalogue, the names Agio ships, then the
	-- client's). Without it the row is not listed, its name is asked (BrowseIndex.Want) and the refresh that follows lists it.
	local function NamedRow(row)
		if not row then
			return nil
		end
		local name = Agio.ItemInfo.Name(row.id)
		if not name then
			Agio.MODULES.BrowseIndex.Want(row.id)
			return nil
		end
		row.name = name
		row.pendingInfo = false
		return row
	end

	-- The browse row of an item id, nil while its name is not loaded.
	local function BrowseRow(id)
		return NamedRow(LocalItemRow(id))
	end

	-- Builds the lazy rows up to `limit` (inclusive) from the index entries; rows already built are kept.
	function N.MaterializeLazyRows(limit)
		local lazy = N.browseLazy
		if not lazy then
			return
		end
		local cap = math.min(#lazy.hits, math.max(0, math.floor(tonumber(limit) or 0)))
		-- The next parts of an order by price: each is ordered in itself, so a row already seen never moves.
		while lazy.orderedTo and lazy.orderedTo < cap and lazy.order == itemOrder do
			local first, last = lazy.orderedTo + 1, math.min(#lazy.hits, lazy.orderedTo + ORDER_NEXT)
			local part = {}
			for i = first, last do
				part[#part + 1] = lazy.hits[i]
			end
			part = Agio.MODULES.ItemListSort.SortByOrder(part, itemOrder, N.HitOrderValue)
			for i = first, last do
				lazy.hits[i] = part[i - first + 1]
			end
			lazy.orderedTo = last
		end
		for i = #lazy.rows + 1, cap do
			local entry = lazy.hits[i]
			local row = entry and LocalItemRow(entry.id) or nil
			if row then
				row.name = entry.name or row.name
				row.pendingInfo = false
				lazy.rows[i] = row
			end
		end
	end

	local ReagentSearch = Agio.MODULES.ReagentSearch
	local reagentSearch = nil
	local Refusal = Agio.Enums.PurchaseRefusal
	local Gate = Agio.AH.Gate
	local SearchTiming = Agio.MODULES.SearchTiming
	-- Browsing queries of the Buy tab. The request gate holds a query it refused for now (throttle or a purchase in flight)
	-- in its one slot: a held query shows the waiting label, never a toast, and is sent again on readiness through the same
	-- gate (no timer here). A newer player action replaces the held query.

	-- Shows a loading label without a hide timer. Bumping loadingSeq cancels the hide timer of an earlier ShowLoading.
	local function SetLoadingLabel(text)
		loadingSeq = loadingSeq + 1
		EmitLoading(true, text)
	end

	-- A held step of the materials sequence stops the sequence with it. (The sequence never sends while the view is hidden.)
	local function StopReagentSequence()
		if reagentSearch then
			reagentSearch.active = false
			reagentSearch.awaiting = false
		end
	end

	local function IsDismissal(reason)
		return reason == Refusal.REPLACED or reason == Refusal.CANCELLED or reason == Refusal.AH_CLOSED
	end

	-- The handlers of a held query: the browsing log names, the waiting label, and the one toast of a query that fails on readiness.
	-- `timing` is the search-timing record of a selected-item search (nil for every other query).
	local function ParkHandlers(kind, label, timing, sentHook)
		return {
			onSent = function(info)
				Agio.Log("info", "ah.buy", "browse.retry", "Parked browsing query sent on readiness", {
					kind = kind, outcome = "sent", attempts = info.attempts, waitedSec = info.waitedSec,
				})
				if timing and timing.trigger == "r" then
					Agio.Log("info", "ah.buy", "search.r.sent", "R search sent on readiness", {
						attempts = info.attempts, waitedSec = info.waitedSec,
					})
				end
				SearchTiming.Park(timing, nil, info.attempts)
				-- An item search may get no answer: its label ends by itself. The other lists are always answered.
				if kind == "search" then
					ShowLoading(label)
				else
					SetLoadingLabel(label)
				end
				if sentHook then sentHook() end
			end,
			onRefused = function(reason, info)
				Agio.Log("info", "ah.buy", "browse.retry", "Parked browsing query refused again", {
					kind = kind, outcome = "refused", attempts = info.attempts, reason = reason,
				})
				SearchTiming.Park(timing, reason, info.attempts)
			end,
			onDrop = function(reason, info)
				if kind == "list_term" then
					StopReagentSequence()
				end
				SearchTiming.Lost(timing, info.timeout and "park_timeout" or reason)
				if kind == "browse" then
					N.QueryLost()
				end
				if info.cancelled or IsDismissal(reason) then
					Agio.Log("info", "ah.buy", "browse.retry.cancelled", "Parked browsing query dropped", {
						kind = kind, reason = reason, attempts = info.attempts, waitedSec = info.waitedSec,
					})
					HideLoading()
				else
					Agio.Log("warn", "ah.buy", "browse.retry", "Parked browsing query failed on readiness", {
						kind = kind, outcome = "failed", attempts = info.attempts,
						reason = reason or Refusal.CALL_FAILED, waitedSec = info.waitedSec,
					})
					HideLoading()
					if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
						-- A wait that ended (the hard timeout, or a retry still refused) shows the wait's own refusal text.
						local waited = reason == Refusal.THROTTLED or reason == Refusal.BUSY
						Agio.Kit.ShowRefusal(waited and reason or Refusal.CALL_FAILED)
					end
				end
			end,
		}
	end

	-- Sends one query through the request gate. A refusal by the throttle or by a purchase in flight parks it in the one
	-- slot (a newer query replaces it, so a query is never sent twice). Any other refusal is one toast. Returns "sent",
	-- "parked" or "refused". A sent query shows its loading label (the existing hide timer).
	-- `opts.automatic` marks a query nobody asked for at this moment (a reload): it queues behind a waiting player request
	-- (Gate.HasWaitingUser) and never replaces one; `opts.itemKey` lets the gate drop it when that request searches the same item.
	local function RunQuery(kind, label, fn, timing, opts)
		if not fn then
			return "refused"
		end
		-- Browse mode has no auction house open: no query is attempted (the gate would refuse it as well).
		if browseMode then
			Agio.Log("warn", "ah.buy", "browse.query_refused", "Auction query not attempted: the window is in browse mode", {
				kind = kind,
			})
			return "refused"
		end
		opts = opts or {}
		local sent, reason
		if opts.automatic and Gate.HasWaitingUser() then
			sent, reason = false, Refusal.BUSY
		else
			sent, reason = fn()
		end
		if sent ~= false then
			ShowLoading(label)
			if opts.onSent then opts.onSent() end
			return "sent"
		end
		if reason == Refusal.THROTTLED or reason == Refusal.BUSY then
			local handlers = ParkHandlers(kind, label, timing, opts.onSent)
			handlers.automatic = opts.automatic == true
			handlers.itemKey = opts.itemKey
			Gate.ParkUser(kind, reason, fn, handlers)
			SearchTiming.Park(timing, reason, 1)
			Agio.Log("info", "ah.buy", "browse.parked", "Browsing query parked until the auction house is ready", {
				kind = kind, reason = reason, attempts = 1,
			})
			SetLoadingLabel(Text("browse_waiting"))
			return "parked"
		end
		SearchTiming.Lost(timing, reason or Refusal.CALL_FAILED)
		HideLoading()
		if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
			Agio.Kit.ShowRefusal(reason or Refusal.CALL_FAILED)
		end
		return "refused"
	end

	-- A search of the selected item, timed (ah-search-timing). The trigger is select, r, purchase_reload or fullscan_reload.
	-- `label` is the status shown while it waits or runs (default: the blocking "Loading offers"); a select over offers
	-- already on screen passes the non-blocking "updating" mark.
	-- `keepNote`: the grid's note stays (the search OfferCheck repeats while the note says it waits).
	local function RunSearchTimed(trigger, itemKey, label, keepNote)
		local timing = SearchTiming.Begin(trigger, itemKey)
		-- A new search clears the note of the last one. Once it is really sent, OfferCheck watches it for an answer.
		if not keepNote then
			N.setOfferNote(nil)
		end
		local status = RunQuery("search", label or Text("loading_offers"), SearchTiming.Wrap(timing, function()
			return Agio.AH.Query.SearchItem(itemKey, "buy")
		end), timing, {
			automatic = trigger == "purchase_reload" or trigger == "fullscan_reload",
			itemKey = itemKey,
			onSent = function()
				if N.offerCheck then N.offerCheck.Sent(itemKey) end
			end,
		})
		if status == "parked" and trigger == "r" then
			Agio.Log("info", "ah.buy", "search.r.parked", "R search refused by the client: parked until it is ready", {
				kind = "search",
			})
		end
		return status
	end

	-- Cancels the held query of the Buy tab. `keep` names the kinds that stay: buy (a purchase the player made).
	local function CancelParkedBrowse(reason, keep)
		keep = keep or {}
		return Gate.CancelUser(reason, function(kind) return not keep[kind] end)
	end

	-- Runs only when a purchase completed (onDone is never called for a failed or cancelled buy). The list is reloaded by
	-- the AH_PURCHASE_SUCCEEDED event (purchaseReload below), not here. The quantity field keeps its number (owner rule): the
	-- purchase only drops the highlights and the middle-click batch. The field is reset by selecting another item and by the
	-- Auction House closing (see SelectItem and AUCTION_HOUSE_CLOSED), and clamped to the units on sale (SyncQtyMax).
	local function AfterPurchaseDone()
		-- A single-auction batch stays after a purchase (owner rule): its list is evaluated again on the reload.
		if lotBatch and lotBatch.single then
			leftHighlight = nil
			return
		end
		ClearHighlights()
	end

	-- A confirmed purchase reloads the item on screen once (AH_PURCHASE_SUCCEEDED). The list shows the item selected
	-- here, so a success reloads it when it is that item: the Buy tab's own purchases, and a Sell-tab purchase of the
	-- same item. A failure, a price change or a gone offer never reaches here (no event), so R keeps blinking for them.
	local purchaseReload = Agio.AH.Buy.NewPurchaseReloader("buy", function(itemID)
		if not root:IsShown() or not Agio.AH.Gate.IsAHOpen() then
			return false
		end
		if not selectedItem or not selectedItem.itemKey or Agio.ItemKey.ToID(selectedItem.itemKey) ~= itemID then
			return false
		end
		RunSearchTimed("purchase_reload", selectedItem.itemKey)
		return true
	end)

	-- Shows `offers` as the list of the selected item, in the grid and in every price of the item on screen.
	function blocks.ShowItemOffers(offers, isComm)
		if not selectedItem then
			return
		end
		selectedItem.offers = offers
		selectedItem.isCommodity = isComm
		-- The list is kept for the rest of this visit: the next select of the item paints it at once (KnownOffers).
		Agio.AH.Query.RememberOffers(selectedItem.itemKey, offers, isComm)
		-- The row of the opened item shows its cheapest live offer, in every list and after every refresh (ListPrices).
		-- Every other open window that uses the item is told by the feed.
		Agio.PriceFeed.Publish({ [selectedItem.key] = ListPrices.CheapestUnit(offers) }, "search")
		selectedItem.minPrice = liveMins[selectedItem.key]
		RenderItems()
		-- Render immediately, then capture min price passively via C_Timer.After(0).
		RenderOffers()
	end

	-- A piece bought from a single-auction batch (owner rule, docs/spec/03 "Single-auction batch"): the row leaves the list on
	-- screen and nothing is asked of the server. The reload stays when the list cannot be right without it: a row of several
	-- pieces, no green auction left, or a list that is not the batch's any more.
	function blocks.singleBatch.TakeBought(itemKey, auctionID)
		local state = blocks.singleBatch
		if not (root:IsShown() and selectedItem and selectedItem.key == itemKey and lotBatch and lotBatch.single
			and lotBatch.itemKey == itemKey) then
			return
		end
		local Lot = Agio.MODULES.BuyLot
		if not Lot.IsWholeAuction(selectedItem.offers, auctionID) then
			return
		end
		state.gone[auctionID] = true
		blocks.ShowItemOffers(Lot.WithoutBought(selectedItem.offers, state.gone), selectedItem.isCommodity)
		-- RenderOffers found the target again (or cleared the batch when it is gone).
		local nextPick = lotBatch and Lot.PickBatchRow(selectedItem.offers, lotBatch.last, state.bought) or nil
		if nextPick then
			state.kept = Agio.ItemKey.ToID(selectedItem.itemKey)
		end
		Agio.Log("info", "ah.buy", "batch.piece_taken", "Bought auction taken off the list without a search", {
			itemID = Agio.ItemKey.ToID(selectedItem.itemKey), auctionID = auctionID, offers = #selectedItem.offers,
			reload = nextPick == nil,
		})
	end

	-- A purchase of the batch failed. When the auction is not what the list says (its price changed, it is gone, the server
	-- refused it or never answered), the list is read again once; any other end (cancelled, busy, no gold) changes nothing.
	function blocks.singleBatch.Failed(itemKey, reason)
		local Refusal = Agio.Enums.PurchaseRefusal
		if not (selectedItem and selectedItem.key == itemKey) then
			return
		end
		if reason == Refusal.ABORTED or reason == Refusal.GAME_ERROR or reason == Refusal.UNCONFIRMED or reason == Refusal.OFFER_GONE
			or reason == Refusal.STALE_QUOTE or reason == Refusal.ROW_UNCONFIRMED or reason == Refusal.INDEX_DESYNC then
			Agio.Log("info", "ah.buy", "batch.reload", "The auction changed: the list of the batch is read again", { reason = reason })
			purchaseReload.Request(Agio.ItemKey.ToID(selectedItem.itemKey))
		end
	end

	local payloadSole = nil
	local soleKey = nil

	local function ReagentEntries()
		if ReagentSearch and type(ReagentSearch.BuildQueue) == "function" then
			return ReagentSearch.BuildQueue
		end
		return function(payload)
			local out = {}
			if type(payload) ~= "table" or type(payload.reagents) ~= "table" then
				return out
			end
			for i = 1, #payload.reagents do
				local r = payload.reagents[i]
				local id = r and (tonumber(r.itemID) or (type(r.itemKey) == "table" and tonumber(r.itemKey.itemID)))
				if id and id > 0 then
					out[#out + 1] = { itemID = id, itemKey = "i:" .. tostring(id), name = r.name, qty = tonumber(r.qty) or 1 }
				end
			end
			return out
		end
	end

	-- A browse item of one item id: the name, quality and icon the client knows (the name hint when it does not know it yet)
	-- and the price the row was built with (`minPrice`, copper). The item key is the one the auction search takes. Shared
	-- by the reagent list and "Más vendidos".
	local function BuildItemById(id, nameHint, minPrice)
		local key = "i:" .. tostring(id)
		local name, quality, icon = nameHint, nil, nil
		if Agio.Client.Has("GetItemInfo") then
			local ok, n, _, q, _, _, _, _, _, _, ic = Agio.SafeCall("ah.buy", "item.getItemInfo", Agio.Client.GetItemInfo, id)
			if ok and type(n) == "string" and n ~= "" then
				name, quality, icon = n, q, ic
			end
		end
		if not icon and Agio.Client.Has("GetItemInfoInstant") then
			-- Instant data is always available, even when the item is not cached yet.
			local okI, instIcon = Agio.SafeCall("ah.buy", "item.iconInstant", function()
				return select(5, Agio.Client.GetItemInfoInstant(id))
			end)
			if okI and type(instIcon) == "number" and instIcon ~= 0 then
				icon = instIcon
			end
		end
		local item = {
			id = id,
			key = key,
			itemKey = Agio.AH.Api.MakeItemKey(id, 0, 0),
			name = name or ("Item #" .. tostring(id)),
			quality = tonumber(quality) or 1,
			icon = (icon and icon ~= 0) and icon or 134400,
			minPrice = minPrice or 0,
			totalQuantity = 0,
			pendingInfo = name == nil,
			maxStack = Agio.ItemInfo and Agio.ItemInfo.Resolve(id),
			link = Agio.AH.Api.GetItemLink and Agio.AH.Api.GetItemLink(id),
			offers = {},
		}
		if Agio.Contracts and Agio.Contracts.MakeItem then
			item = Agio.Contracts.MakeItem(item)
		end
		return MarkMarket(item)
	end

	-- Builds a browse item for a reagent that has no live auction row yet, so the list shows
	-- every requested reagent (even those with no auctions) instead of nothing.
	local function BuildReagentBrowseItem(entry)
		local id = tonumber(entry.itemID)
		if not id or id <= 0 then
			return nil
		end
		local copper, _, tag = Agio.PriceEngine.GetReference("i:" .. tostring(id), { house = Agio.AH.GetOpenHouseKey() })
		local item = BuildItemById(id, entry.name, (tag == "lowest" and copper) or 0)
		if item then
			item.wantedQty = tonumber(entry.qty)
		end
		return item
	end

	-- "Más vendidos": the rows are the first entries of the core ranking that the player has not hidden (TopSellers),
	-- and the hidden items are listed on their own. The ranking is read through Agio.PriceEngine only.
	-- The open house decides the ranking (neutral uses its own sales data); browse mode (house closed) stays on the own house.
	N.TopSellersHouse = function()
		local AH = Agio.AH
		local open = AH and type(AH.GetOpenHouseKey) == "function" and AH.GetOpenHouseKey() or nil
		if not open then
			return nil
		end
		local own = type(AH.PlayerHouseKey) == "function" and AH.PlayerHouseKey() or nil
		if own and open == own then
			return nil
		end
		return open
	end

	local function IsTopSellerHidden(entry)
		local id = Agio.ItemKey.ToID(entry.key)
		return id ~= nil and Agio.Config.IsTopSellerHidden(id)
	end

	local function RebuildTopSellerRows()
		local PE = Agio.PriceEngine
		local house = N.TopSellersHouse()
		local ranking
		local waiting = false
		if house ~= nil and PE and type(PE.HasSalesData) == "function" then
			local has = PE.HasSalesData(nil, house)
			if has == nil then
				-- The non-own house ranking is still warming up: never call GetTopSellers here (it would drop the
				-- warm-up and build synchronously). RefreshTopSellersOffered registered the callback and rebuilds once ready.
				ranking = {}
				waiting = true
			else
				ranking = (has and PE.GetTopSellers and PE.GetTopSellers(house)) or {}
			end
		else
			ranking = (PE and PE.GetTopSellers and PE.GetTopSellers(house)) or {}
		end
		local wasWaiting = N.topRankingWaiting == true
		N.topRankingWaiting = waiting
		topRankingSize = #ranking
		if navMode == "topsellers" then
			if waiting then
				SetLoadingLabel(Text("browse_waiting"))
			elseif wasWaiting then
				EmitLoading(false)
			end
		end
		-- Browse mode hides the box on this tab, so a text left in it filters nothing.
		local q = browseMode and "" or GetSearchText()
		local visible = Agio.MODULES.TopSellers.Visible(ranking, IsTopSellerHidden)
		local built = {}
		for i = 1, #visible do
			local e = visible[i]
			local id = Agio.ItemKey.ToID(e.key)
			if id then
				-- The row price is the latest cheapest reading; the market value is kept for the % Mkt figure of the row.
				local item = BuildItemById(id, nil, e.lowest or 0)
				if browseMode then
					item = NamedRow(item)
				end
				if item then
					built[#built + 1] = item
				end
			end
		end
		local matcher = Agio.ItemMatch
		topRows = matcher.FilterWide(built, q, function(item, parts, allowFuzzy)
			return matcher.MatchesWide(item.name or "", parts, allowFuzzy)
		end)
		local hiddenBuilt = {}
		local hidden = Agio.Config.GetHiddenTopSellers()
		for i = 1, #hidden do
			local row = BuildItemById(hidden[i].itemID, hidden[i].name, 0)
			if browseMode then
				row = NamedRow(row)
			end
			if row then
				hiddenBuilt[#hiddenBuilt + 1] = row
			end
		end
		hiddenTopRows = matcher.FilterWide(hiddenBuilt, q, function(row, parts, allowFuzzy)
			return matcher.MatchesWide(row.name or "", parts, allowFuzzy)
		end)
		if navMode == "topsellers" then
			N.browseLazy = nil
			browseItems = topRows
		end
	end

	SetTopHidden = function(hidden)
		topHidden = hidden and true or false
		RebuildTopSellerRows()
		itemScrollOffset = 0
		RenderItems()
	end

	local function StartNextQueued()
		if not reagentSearch or not reagentSearch.active then
			return
		end
		-- The sequence sends only while the Buy view is on screen. Its safety timer and its answers call this step too, so
		-- a hidden view ends the sequence here, before anything is sent (a tab change or the window closing).
		if not root:IsShown() then
			Agio.Log("info", "ah.buy", "reagent_search.stopped", "Materials search stopped: the Buy view is hidden", {
				idx = listQueueIdx, total = #listQueue,
			})
			StopReagentSequence()
			listQueue = {}
			listQueueIdx = 0
			HideLoading()
			return
		end
		if listQueueIdx >= #listQueue then
			listQueue = {}
			listQueueIdx = 0
			if reagentSearch.active then
				reagentSearch.active = false
				reagentSearch.awaiting = false
				if payloadSole and soleKey then
					-- single reagent: open its offers like a manual click
					for i = 1, #browseItems do
						if browseItems[i].key == soleKey then
							SelectItem(browseItems[i], false)
							-- The same item again is no new selection: its quantity is set here.
							blocks.ApplyWantedQty(browseItems[i])
							break
						end
					end
				end
			end
			HideLoading()
			return
		end
		listQueueIdx = listQueueIdx + 1
		local entry = listQueue[listQueueIdx]
		if not entry then
			HideLoading()
			return
		end
		-- Search by item ID, never by name: placeholder names ("Item #x") are not searchable.
		local itemKey = (type(entry.itemKey) == "table" and entry.itemKey)
			or (Agio.AH.Api.MakeItemKey and Agio.AH.Api.MakeItemKey(entry.itemID, 0, 0))
			or nil
		if not itemKey then
			Agio.Log("warn", "ah.buy", "reagent_search.no_key", "Reagent skipped: no item key", { itemID = entry.itemID })
			StartNextQueued()
			return
		end
		reagentSearch.awaiting = true
		-- A refused step is parked in the one slot (the sequence waits on it), or a refusal that is not parkable ends the
		-- reagent list: it is not queued and not sent again. A sent step arms its safety net below, once.
		local myIdx = listQueueIdx
		local status = RunQuery("list_term", Text("loading_reagent"), function()
			local ok, reason = Agio.AH.Query.SearchItem(itemKey, "buy")
			if ok ~= false and _G.C_Timer and type(_G.C_Timer.After) == "function" then
				-- Safety net: never let one unanswered item stall the whole reagent search.
				_G.C_Timer.After(1.5, function()
					Agio.SafeCall("ah.buy", "reagent_search.timeout", function()
						if reagentSearch and reagentSearch.active and reagentSearch.awaiting and listQueueIdx == myIdx then
							Agio.Log("debug", "ah.buy", "reagent_search.timeout", "Reagent search step timed out", { idx = myIdx })
							reagentSearch.awaiting = false
							StartNextQueued()
						end
					end)
				end)
			end
			return ok, reason
		end)
		if status == "parked" then
			return
		end
		if status == "refused" then
			Agio.Log("warn", "ah.buy", "reagent_search.refused", "Reagent search refused; the list stops", {
				itemID = entry.itemID,
				idx = listQueueIdx,
			})
			reagentSearch.awaiting = false
			reagentSearch.active = false
		end
	end

	-- Results of a reagent item search: fill the row with live offers, then advance the queue.
	local function HandleReagentResults()
		if not reagentSearch or not reagentSearch.active or not reagentSearch.awaiting then
			return false
		end
		local entry = listQueue[listQueueIdx]
		if not entry then
			return false
		end
		local itemKey = (type(entry.itemKey) == "table" and entry.itemKey) or Agio.AH.Api.MakeItemKey(entry.itemID, 0, 0)
		local offers, isComm = Agio.AH.Query.GetSearchOffers(itemKey, nil)
		if type(offers) ~= "table" then
			offers = {}
		end
		-- The price of the answer is stored by the query's central recorder (from the event): no write here.
		for i = 1, #listAccum do
			local it = listAccum[i]
			if it.key == entry.itemKey then
				it.offers = offers
				it.isCommodity = isComm
				it.minPrice = offers[1] and offers[1].price or it.minPrice or 0
				local units = 0
				for j = 1, #offers do
					units = units + (tonumber(offers[j].qty) or 0)
				end
				it.totalQuantity = units
				break
			end
		end
		reagentSearch.awaiting = false
		RenderItems()
		Agio.Log("debug", "ah.buy", "reagent_search.result", "Reagent results received", {
			itemID = entry.itemID,
			idx = listQueueIdx,
			offers = #offers,
		})
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(0.1, function()
				Agio.SafeCall("ah.buy", "reagent_search.next", StartNextQueued)
			end)
		else
			StartNextQueued()
		end
		return true
	end

	-- Single shared entry point for every "search reagents in the AH" action (overlay button,
	-- Hub guide/craft/material rows). Searches by item ID, never by name, and parks the request
	-- when the AH is not ready yet.
	local function ConsumeReagentSearch(payload)
		if type(payload) ~= "table" then
			return false
		end
		if not Agio.AH.Api.IsAvailable() then
			Agio.Log("warn", "ah.buy", "reagent_search.refused", "Reagent AH search refused: auction house not open")
			if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then Agio.Kit.ShowRefusal("ah_unavailable") end
			return false
		end
		-- The user usually runs the search from the profession window: bring our AH forward.
		-- (root is the Buy view: showing it directly would bypass the tab state, so do nothing;
		-- AHFrame selects the Buy tab before calling this.)
		local build = ReagentEntries()
		local entries = build(payload)
		if #entries == 0 then
			Agio.Log("warn", "ah.buy", "reagent_search.empty", "Reagent AH search ignored: no item IDs in payload", {
				recipeID = payload.recipeID,
			})
		if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then Agio.Kit.ShowRefusal("no_item_ids") end
			return false
		end
		CancelParkedBrowse("query_changed")
		listQueue = {}
		listQueueIdx = 0
		listAccum = {}
		itemScrollOffset = 0
		ClearHighlights()
		ResetAmountToDefault()
		-- A materials search replaces the list: a price refresh of the previous list ends with it.
		if refresh then refresh.Stop("query_changed") end
		if navMode ~= "search" then
			navMode = "search"
			if RenderNav then RenderNav() end
		end
		reagentSearch = { active = true, entries = entries, awaiting = false }
		payloadSole = (#entries == 1) and entries[1] or nil
		soleKey = payloadSole and entries[1].itemKey or nil
		local shown = {}
		for i = 1, #entries do
			shown[i] = BuildReagentBrowseItem(entries[i])
			listQueue[i] = entries[i]
		end
		listAccum = shown
		N.browseLazy = nil
		browseItems = shown
		RenderItems()
		RenderOffers()
		SetLoadingLabel(Text("loading_materials", #entries))
		Agio.Log("info", "ah.buy", "reagent_search.start", "Reagent AH search started", {
			recipeID = payload.recipeID,
			count = #entries,
		})
		StartNextQueued()
		return true
	end

	function root:SearchReagents(payload)
		return Agio.SafeCall("ah.buy", "root.searchReagents", ConsumeReagentSearch, payload) and true or false
	end

	-- Called when the Buy view is hidden: a running search must not keep a stale queue alive.
	function root:CancelReagentSearch()
		-- The view is hidden: a parked query of this view is dropped with it (it is never sent while hidden), and so
		-- are the price refresh and the materials sequence.
		if refresh then refresh.Stop("view_hidden") end
		if N.offerCheck then N.offerCheck.Cancel("view_hidden") end
		-- A list with no page yet ends with the view; one with rows keeps them and asks no page while it is hidden.
		N.ParkPages("view_hidden")
		CancelParkedBrowse(Agio.Enums.PurchaseRefusal.AH_CLOSED)
		if reagentSearch then
			reagentSearch.active = false
			reagentSearch.awaiting = false
			Agio.Log("debug", "ah.buy", "reagent_search.cancelled", "Reagent AH search cancelled", {
				idx = listQueueIdx,
				total = #listQueue,
			})
		end
		listQueue = {}
		listQueueIdx = 0
		HideLoading()
	end


	-- Browse mode (Ver subasta, no auction house open): the lists read only what Agio knows and no query is sent.
	-- Categorías lists the categories built from the known items (CategoryTree) and Más vendidos the ranking.
	-- Every row needs its name (BrowseRow). The browse list has no text search: the item finder covers that.
	-- With the Auction House open a category, or a text search, lists what the house answers, a page at a time (KnownBrowse):
	-- N.known.job is the page job of the list on screen, `gen` the number every new query and cancel bumps, `sent` the browse query
	-- of the list in the ledger (Query.BrowseLedger): a later query of anything else took its results out of the client.
	N.known = { job = nil, gen = 0, sent = -1 }
	-- The house did not answer the list's query in time: the list says so instead of loading for ever.
	N.noAnswer = false

	-- The order value of an index entry (id, key, name), the one its row would have, without building the row.
	function N.HitOrderValue(entry)
		if itemOrder == "name" and entry.folded then
			return entry.folded
		end
		local probe = { id = entry.id, key = entry.key, name = entry.name }
		if itemOrder == "price" or itemOrder == "mkt" then
			local lowest, market = ListPrices.Stored(entry.key or entry.id, Agio.AH.GetOpenHouseKey())
			probe.minPrice, probe.marketPrice = lowest or 0, market
		end
		return ItemOrderValue(probe)
	end

	-- Shows the rows of `hits` (BrowseIndex entries) at once, built lazily a chunk at a time.
	-- `hits` come in the menu's order (OrderHits), so the list loads in parts in every order; `listed` are the same items, all of
	-- them, in name order (the Manual order). `order` is the menu order `hits` have: while it is the menu's, the rows are drawn as they
	-- are; else DisplayedItems orders the built rows.
	-- `orderedTo` is how many of the first hits an order by price has ordered (nil: all of them).
	function N.ShowLazyRows(hits, listed, orderedTo)
		if hits == listed then
			-- The list changes `hits` in place (a new order); `listed` stays whole.
			hits = {}
			for i = 1, #listed do
				hits[i] = listed[i]
			end
		end
		N.browseLazy = { hits = hits, rows = {}, listed = listed, order = itemOrder, orderedTo = orderedTo }
		browseItems = N.browseLazy.rows
		-- A list read again because a price arrived stays where the player had it (N.RefreshBrowseQuotes).
		local keep = N.keepBrowseScroll or 0
		N.keepBrowseScroll = nil
		N.MaterializeLazyRows(math.min(#hits, math.max(BROWSE_CHUNK, keep + N.visibleItemRows)))
		itemScrollOffset = keep
	end

	-- Orders index entries by the order menu, before any row is built, and gives the result to done(ordered, orderedTo). The names are
	-- in the index, so the name order takes the whole list. An order by price reads only the first ORDER_BLOCK items (orderedTo says
	-- so) and the rest follows in name order until the player reaches it (MaterializeLazyRows): reading every price of a category is
	-- slow and takes memory. The work is a few milliseconds per frame; a short list ends in this call. A
	-- newer order, a new query or a list that left the screen (N.known.gen) drops it. With `cover`, an order that takes more than a
	-- moment shows the loading rows in place of the old list (N.IsOrdering).
	function N.OrderHits(hits, done, cover)
		N.orderToken = (N.orderToken or 0) + 1
		local token, gen = N.orderToken, N.known.gen
		local key = itemOrder
		if key == "" then
			done(hits)
			return
		end
		local clock = _G.debugprofilestop or function() return 0 end
		local part, orderedTo = hits, nil
		if key ~= "name" and #hits > ORDER_BLOCK then
			part, orderedTo = N.FirstHits(hits, ORDER_BLOCK), ORDER_BLOCK
		end
		local sorting = Agio.MODULES.ItemListSort.NewJob(part, N.HitOrderValue)
		local frames, t0 = 0, 0
		local function Over() return clock() - t0 >= ORDER_MS end
		local function Slice()
			if token ~= N.orderToken or gen ~= N.known.gen then
				return
			end
			if key ~= itemOrder then
				N.OrderHits(hits, done, cover)
				return
			end
			frames = frames + 1
			t0 = clock()
			if not sorting.Step(Over) then
				_G.C_Timer.After(0, Slice)
				if cover and frames == ORDER_COVER_FRAMES then
					N.coverToken, N.coverGen = token, gen
					RenderItems()
				end
				return
			end
			N.coverToken = nil
			Agio.Log("debug", "ah", "browse.list.ordered", "List ordered before its rows are built", {
				order = key, items = #hits, ordered = orderedTo or #hits, frames = frames,
			})
			local out = sorting.out
			for i = #out + 1, #hits do
				out[i] = hits[i]
			end
			done(out, orderedTo)
		end
		Slice()
	end

	-- True while the list on screen is being ordered and the loading rows stand in for it.
	function N.IsOrdering()
		return N.coverToken ~= nil and N.coverToken == N.orderToken and N.coverGen == N.known.gen
	end

	-- True while the item list has nothing to show yet and something is on its way: the loading rows show.
	function N.IsListLoading(total)
		if N.IsOrdering() then
			return true
		end
		if navMode == "topsellers" then
			return total == 0 and not topHidden and N.topRankingWaiting == true
		end
		if total > 0 or navMode ~= "categories" then
			return false
		end
		if browseMode then
			return (N.browseSearchOn and not N.browseSearchDone)
				or (GetSearchText() == "" and type(selectedCatFilters) == "table" and CatalogIndex() == nil)
		end
		-- The first page of the house, or the known names that join a text search.
		local job = N.known.job
		return job ~= nil and not N.noAnswer and (job.pages == 0 or job.joining == true or Agio.MODULES.KnownBrowse.HasMore(job))
	end

	-- The first `limit` entries of a list (the list itself when it is not longer).
	function N.FirstHits(hits, limit)
		if #hits <= limit then
			return hits
		end
		local out = {}
		for i = 1, limit do
			out[i] = hits[i]
		end
		return out
	end

	-- The named items of a category filter the index holds, in name order, and their total. Never builds the index.
	function N.KnownHits(filters)
		local BI = Agio.MODULES.BrowseIndex
		local index = BI.Peek()
		if not index then
			return nil, 0
		end
		return BI.Filter(index, filters, math.max(1, #index.entries))
	end

	-- The text search of browse mode (Ver subasta, #158): the names of the index that match the text, no query to the client.
	-- N.browseSearchOn is set while the box holds a text on the Categorías tab; N.browseSearchDone once its answer is listed.
	function N.CancelBrowseDebounce()
		N.browseDebounce = (N.browseDebounce or 0) + 1
	end

	function N.CancelBrowseSearch()
		N.CancelBrowseDebounce()
		Agio.MODULES.BrowseIndex.CancelNameSearch()
		N.browseSearchOn = false
		N.browseSearchDone = false
	end

	-- Lists the index names that match the text. The rows of the last answer stay until the new one is ready; an index not built
	-- yet waits for it (BROWSE_INDEX_CHANGED reads the list again when it is ready).
	function N.BrowseSearchList(q)
		N.browseSearchOn = true
		N.browseSearchDone = false
		local keep = N.keepBrowseScroll -- for this answer only: a newer text starts at the top
		N.keepBrowseScroll = nil
		local index = Agio.MODULES.BrowseIndex.Peek()
		if not index then
			SetLoadingLabel(Text("browse_waiting"))
			RenderItems()
			return
		end
		Agio.MODULES.BrowseIndex.StartNameSearch(index, q, function(hits)
			if not N.browseSearchOn or GetSearchText() ~= q then
				return
			end
			N.OrderHits(hits, function(ordered, orderedTo)
				if not N.browseSearchOn or GetSearchText() ~= q then
					return
				end
				N.browseSearchDone = true
				N.keepBrowseScroll = keep and itemScrollOffset
				N.ShowLazyRows(ordered, hits, orderedTo)
				RenderItems()
			end, keep == nil)
		end, math.max(1, #index.entries))
	end

	local function TriggerBrowseList()
		N.UseModeOrder()
		-- The text box searches the names of every known item, on the Categorías tab only (Más vendidos has no box). The text
		-- stays in the box when the tab changes, so going back to Categorías searches it again.
		local typed = GetSearchText()
		if navMode == "categories" and typed ~= "" then
			N.BrowseSearchList(typed)
			return
		end
		N.CancelBrowseSearch()
		if navMode == "topsellers" then
			RebuildTopSellerRows()
			RenderItems()
			return
		end
		local clock = _G.debugprofilestop or function() return 0 end
		local t0 = clock()
		local hits = {} ---@type table[]
		local total = 0
		-- No category picked: no list (the item list says so, see ItemsEmptyText). The index not built yet: the list waits for it
		-- (BROWSE_INDEX_CHANGED reads the list again when it is ready).
		if navMode == "categories" and type(selectedCatFilters) == "table" then
			if CatalogIndex() == nil then
				SetLoadingLabel(Text("browse_waiting"))
			end
			local known, count = N.KnownHits(selectedCatFilters)
			hits, total = known or {}, count or 0
		end
		-- The list on screen stays until the new one is ordered; one read again keeps the player's place.
		local keep = N.keepBrowseScroll ~= nil
		N.keepBrowseScroll = nil
		N.OrderHits(hits, function(ordered, orderedTo)
			N.keepBrowseScroll = keep and itemScrollOffset or nil
			N.ShowLazyRows(ordered, hits, orderedTo)
			Agio.Log("info", "ah", "browse.list", "Browse list read from the known items", {
				mode = navMode, results = #hits, loaded = #browseItems, total = total,
			}, math.floor(clock() - t0 + 0.5))
			RenderItems()
		end, not keep)
	end

	-- The quotes changed (browse mode): the rows on screen are read again with their prices, and the list keeps its scroll.
	function N.RefreshBrowseQuotes()
		if not browseMode or not root:IsShown() then
			return
		end
		Agio.SafeCall("ah", "browse.quotes", function()
			page.Layout()
			RenderNav(true)
			N.keepBrowseScroll = itemScrollOffset
			TriggerBrowseList()
			N.keepBrowseScroll = nil
		end)
	end

	-- Runs the leave (enter false) or the enter (enter true) of the item rows under the mouse, around a repaint of the list.
	function N.HoverItemRows(enter)
		for i = 1, #itemButtons do
			local btn = itemButtons[i]
			if btn:IsShown() and btn:IsMouseOver() then
				local script = btn:GetScript(enter and "OnEnter" or "OnLeave")
				if script then
					script(btn)
				end
			end
		end
	end

	-- The rows left under the view when the next page is asked.
	N.PAGE_AHEAD_ROWS = 20
	do
	-- The seconds the first page may take, from the moment its query is sent.
	local FIRST_PAGE_SEC = 8

	local function After(sec, fn)
		local timer = _G.C_Timer
		if timer and type(timer.After) == "function" then
			timer.After(sec, function() Agio.SafeCall("ah.buy", "browse.page", fn) end)
		elseif sec == 0 then
			fn()
		end
	end

	-- The order the house gives its pages in: by name, or by price for the orders that read prices.
	function N.OrdersByName()
		return itemOrder == "name" or itemOrder == ""
	end

	-- Cancels the pages of the list on screen (a newer query, another tab or mode, the house closed): no later answer touches it.
	function N.CancelKnownBrowse(reason)
		N.known.gen = N.known.gen + 1
		N.noAnswer = false
		local job = N.known.job
		N.known.job = nil
		if job then
			if job.multi then
				local bIdx = job.multi.batchIdx
				-- Only a batch still without its whole answer can answer late.
				if reason ~= "ah_closed" and bIdx and bIdx > 0 and job.multi.batchIdSets and not job.multi.batchAnswered[bIdx] then
					N.known.lastCancelledBatchIds = job.multi.batchIdSets[bIdx]
				else
					N.known.lastCancelledBatchIds = nil
				end
				Agio.MODULES.BrowseIndex.CancelNameSearch()
			elseif reason == "ah_closed" then
				N.known.lastCancelledBatchIds = nil
			end
			browseAwaiting = false
			Agio.MODULES.KnownBrowse.Cancel(job, reason)
			HideLoading()
		end
	end

	-- The view leaves the screen: a list with rows goes on where it was when the player comes back.
	function N.ParkPages(reason)
		local job = N.known.job
		if job and #browseItems == 0 then
			N.CancelKnownBrowse(reason)
		end
	end

	-- Asks the client for the next page. It goes through the request gate as a background query: it yields to a player request and to
	-- a purchase, and it waits while a price refresh runs. When another query replaced the list's results in the client, the list's
	-- own query is sent again: the rows already seen are skipped.
	function N.RequestPage(job)
		if N.PriceRefreshRunning() then
			return false, "price_refresh"
		end
		if job.multi then
			-- Partial answer of the current batch: ask the game for the rest of this same batch without resetting consumed.
			if not job.multi.batchFull and job.multi.batchIdx > 0 then
				if not Agio.AH.Api.Has("RequestMoreBrowseResults") then
					return false, "unavailable"
				end
				local ok, reason = Agio.AH.Gate.CanSend("sniper")
				if not ok then
					return false, reason
				end
				if not Agio.AH.Api.RequestMoreBrowseResults() then
					return false, "client"
				end
				browseAwaiting = true
				return true
			end
			if job.multi.batchIdx >= #job.multi.batches then
				return false, "done"
			end
			-- Query.SearchItemKeys enforces Gate.CanSend("refresh"); do not check Gate a second time here.
			local prevConsumed, prevCatchUp, prevEmpty = job.consumed, job.catchUp, job.emptyRun
			job.multi.batchIdx = job.multi.batchIdx + 1
			job.multi.batchFull = false
			-- Every SearchItemKeys batch replaces the client's browse results: always read the new batch from entry 0.
			job.consumed, job.catchUp, job.emptyRun = 0, 0, 0
			local sent, sendReason = job.send("sniper")
			if sent == false then
				job.multi.batchIdx = job.multi.batchIdx - 1
				job.multi.batchFull = true
				job.consumed, job.catchUp, job.emptyRun = prevConsumed, prevCatchUp, prevEmpty
				return false, sendReason
			end
			return true
		end
		if Agio.AH.Query.BrowseLedger().sent ~= N.known.sent then
			Agio.MODULES.KnownBrowse.Restart(job)
			return job.send("sniper")
		end
		if not Agio.AH.Api.Has("RequestMoreBrowseResults") then
			return false, "unavailable"
		end
		local ok, reason = Agio.AH.Gate.CanSend("sniper")
		if not ok then
			return false, reason
		end
		if not Agio.AH.Api.RequestMoreBrowseResults() then
			return false, "client"
		end
		browseAwaiting = true
		return true
	end

	-- A page of the house is ready: its rows go after the ones on screen, ordered among themselves (DisplayedItems).
	function N.AddPage(job, items, info)
		for i = 1, #items do
			items[i].listPage = info.page
			browseItems[#browseItems + 1] = items[i]
		end
		N.noAnswer = false
		if info.page == 1 then
			HideLoading()
		end
		if job.text and not Agio.MODULES.KnownBrowse.HasMore(job) then
			N.JoinKnownNames(job)
		end
		RenderItems()
		if N.tourProbe and N.tourProbe.active and N.tourProbe.state == "waiting_rows" then
			Agio.SafeCall("tour", "probe.rowsReady", function()
				if N.tourProbeOnRowsReady then
					N.tourProbeOnRowsReady()
				end
			end)
		end
	end

	-- A text search also lists the items Agio knows by that name that nobody sells now, after the ones of the house, with their last
	-- known price. The rows are built a few milliseconds per frame. For multi-term searches, only items from batches that answered
	-- in full (within the 500-item cap) are eligible: unanswered, refused, unfinished partial, or unasked items are never listed
	-- as unsold.
	function N.JoinKnownNames(job)
		if job.joined then
			return
		end
		job.joined, job.joining = true, true
		local BI, KB = Agio.MODULES.BrowseIndex, Agio.MODULES.KnownBrowse
		local clock = _G.debugprofilestop or function() return 0 end
		local function Live() return N.known.job == job end
		local function JoinHits(hits)
			local rows, i = {}, 0
			local function Slice()
				if not Live() then
					return
				end
				local t0 = clock()
				while i < #hits do
					i = i + 1
					local row = not job.seen[hits[i].id] and LocalItemRow(hits[i].id) or nil
					if row then
						row.name, row.pendingInfo, row.listPage = hits[i].name or row.name, false, "known"
						rows[#rows + 1] = row
					end
					if KB.OverBudget(t0, KB.CONVERT_MS) then
						break
					end
				end
				if i < #hits then
					After(0, Slice)
					return
				end
				job.joining = false
				for r = 1, #rows do
					browseItems[#browseItems + 1] = rows[r]
				end
				Agio.Log("info", "ah", "browse.search.known", "Known items without a quote joined the text search", {
					added = #rows, total = #browseItems,
				})
				RenderItems()
			end
			Slice()
		end
		if job.multi then
			local eligible = {}
			for b = 1, #job.multi.batches do
				if job.multi.batchAnswered[b] then
					local ids = job.multi.batchHits[b]
					if ids then
						for i = 1, #ids do
							eligible[#eligible + 1] = ids[i]
						end
					end
				end
			end
			JoinHits(eligible)
			return
		end
		BI.StartPrewarm(function()
			local index = BI.Peek()
			if not Live() then
				return
			end
			if not index then
				job.joining = false
				RenderItems()
				return
			end
			BI.StartNameSearch(index, job.text, function(hits)
				if not Live() then
					return
				end
				JoinHits(hits)
			end)
		end)
	end

	-- The list's query got no answer in time, or was dropped before it was sent: its loading rows end with a message. An answer that
	-- comes later is still taken.
	function N.QueryLost()
		local job = N.known.job
		if not job or job.pages > 0 or N.noAnswer then
			return
		end
		N.noAnswer = true
		Agio.Log("warn", "ah", "browse.category.no_answer", "The house did not answer the list's query", { text = job.text ~= nil })
		-- Multi-term searches never mark unanswered batch items as unsold.
		if job.text and not job.multi then
			N.JoinKnownNames(job)
		end
		HideLoading()
		RenderItems()
	end

	local MULTI_SEARCH_CAP = 500 -- at most 10 batches of 50 keys per multi-term live search

	-- True when a comma-containing text (with no ";") matches the start of a known item name as one whole string,
	-- so it should be sent to the game as one search (e.g. "Thunderfury, Blessed Blade of the Windseeker").
	local function IsSingleCommaItemName(text, wideParts)
		if not wideParts or not wideParts.fullQuery or text:find(";", 1, true) then
			return false
		end
		local index = Agio.MODULES.BrowseIndex.Peek()
		if not index or not index.entries then
			return false
		end
		local fq = wideParts.fullQuery
		local norm = Agio.ItemMatch.NormalizeWide
		for i = 1, #index.entries do
			local e = index.entries[i]
			if e and e.name then
				local key = e.searchKey or norm(e.name)
				if key == fq or key:find(fq, 1, true) == 1 then
					return true
				end
			end
		end
		return false
	end

	-- Starts the list of a category or of a text search: loading rows until the first page is ready.
	function N.StartPages(filters, implicit, text)
		local KB = Agio.MODULES.KnownBrowse
		local BI = Agio.MODULES.BrowseIndex
		N.browseLazy = nil
		browseItems = {}
		itemScrollOffset = 0
		local rawText = tostring(text or "")
		local wideParts = Agio.ItemMatch.ParseWide(rawText)
		local isSingleCommaName = (#wideParts > 1) and IsSingleCommaItemName(rawText, wideParts) or false
		local isMulti = (#wideParts > 1) and not isSingleCommaName
		local sendText = rawText
		if not isMulti and #wideParts == 1 and rawText:find("[;,]") then
			sendText = wideParts[1].raw
		end
		local job
		job = KB.NewJob({
			staleReason = function() return N.known.job ~= job and "superseded" or nil end,
			step = Agio.AH.Query.StepBrowseAnswer,
			finish = Agio.AH.Query.EndBrowseAnswer,
			-- The market value of the pricebook: the price history is not read for a list.
			markMarket = function(item)
				local copper, _, tag = Agio.PriceEngine.GetReference(item.key,
					{ market = true, house = Agio.AH.GetOpenHouseKey(), noHistory = true })
				item.marketPrice = tag == "typical" and copper or nil
			end,
			requestMore = N.RequestPage,
			after = After,
			schedule = function(fn) After(0, fn) end,
			page = function(items, info) N.AddPage(job, items, info) end,
		})
		job.text = rawText ~= "" and rawText or nil
		job.filters, job.byName = filters, N.OrdersByName()
		job.watch = function()
			if N.known.job == job and not KB.IsBusy(job) then
				N.QueryLost()
			end
		end
		if isMulti then
			local perBatch = Agio.AH.Query.REFRESH_KEYS_PER_REQUEST or 50
			job.multi = { batchIdx = 0, batches = {}, batchHits = {}, batchIdSets = {}, batchAnswered = {}, batchFull = false, searching = true }
			job.send = function()
				local batch = job.multi.batches[job.multi.batchIdx]
				if not batch or #batch == 0 then
					return false, "empty"
				end
				local sent, reason = Agio.AH.Query.SearchItemKeys(batch)
				browseAwaiting = sent ~= false
				if browseAwaiting then
					N.known.sent = Agio.AH.Query.BrowseLedger().sent
					After(FIRST_PAGE_SEC, job.watch)
				end
				return sent, reason
			end
			N.known.job = job
			local function OnMultiHits(hits)
				if N.known.job ~= job or job.cancelled then
					return
				end
				job.multi.searching = false
				if not hits or #hits == 0 then
					N.noAnswer = false
					HideLoading()
					RenderItems()
					return
				end
				local batches, batchHits, batchIdSets, cur, curHits, curSet = {}, {}, {}, {}, {}, {}
				for i = 1, #hits do
					local id = hits[i].id
					if id then
						cur[#cur + 1] = Agio.AH.Api.MakeItemKey(id, 0, 0)
						curHits[#curHits + 1] = hits[i]
						curSet[id] = hits[i].name or ""
						if #cur >= perBatch then
							batches[#batches + 1] = cur
							batchHits[#batchHits + 1] = curHits
							batchIdSets[#batchIdSets + 1] = curSet
							cur, curHits, curSet = {}, {}, {}
						end
					end
				end
				if #cur > 0 then
					batches[#batches + 1] = cur
					batchHits[#batchHits + 1] = curHits
					batchIdSets[#batchIdSets + 1] = curSet
				end
				if #batches == 0 then
					HideLoading()
					RenderItems()
					return
				end
				job.multi.batches = batches
				job.multi.batchHits = batchHits
				job.multi.batchIdSets = batchIdSets
				job.multi.batchIdx = 1
				if RunQuery("browse", Text("loading_search"), job.send) == "refused" then
					N.noAnswer = true
					HideLoading()
					RenderItems()
				end
			end
			BI.StartPrewarm(function()
				if N.known.job ~= job or job.cancelled then
					return
				end
				local index = BI.Peek()
				if not index then
					job.multi.searching = false
					N.noAnswer = false
					HideLoading()
					RenderItems()
					return
				end
				BI.StartNameSearch(index, rawText, OnMultiHits, MULTI_SEARCH_CAP)
			end)
			RenderItems()
			return
		end
		job.send = function(owner)
			local sent, reason = Agio.AH.Query.Browse(sendText, filters, implicit, owner, job.byName)
			browseAwaiting = sent ~= false
			if browseAwaiting then
				N.known.sent = Agio.AH.Query.BrowseLedger().sent
				if job.pages == 0 then
					After(FIRST_PAGE_SEC, job.watch)
				end
			end
			return sent, reason
		end
		N.known.job = job
		-- The index says which category an item is of: it is built in the background for the check of a late answer (TakePage).
		BI.StartPrewarm()
		if RunQuery("browse", Text("loading_search"), job.send) == "refused" then
			N.noAnswer = true
		end
		RenderItems()
	end

	-- The house's answer of the list on screen, read over frames. A late answer of another category is ignored, and the list keeps
	-- waiting for its own.
	function N.TakePage()
		local job, KB = N.known.job, Agio.MODULES.KnownBrowse
		if not job or not KB.IsWaiting(job) or Agio.AH.Query.BrowseLedger().sent ~= N.known.sent then
			return
		end
		local session = Agio.AH.Query.BeginBrowseAnswer(job.consumed)
		if not session then
			return
		end
		if job.multi then
			local idSet = job.multi.batchIdSets and job.multi.batchIdSets[job.multi.batchIdx] or nil
			if idSet and #session.raw > 0 then
				-- The game answers a batch with items of that batch only: one item from outside means an older request.
				local ownAnswer = true
				for i = 1, #session.raw do
					local key = session.raw[i].itemKey
					local id = type(key) == "table" and tonumber(key.itemID) or nil
					if not id or not idSet[id] then
						ownAnswer = false
						break
					end
				end
				if not ownAnswer then
					Agio.Log("info", "ah", "browse.multi.stale", "Late answer of another search ignored", { entries = #session.raw })
					return
				end
			end
		elseif job.text and N.known.lastCancelledBatchIds and #session.raw > 0 then
			local cancelled = N.known.lastCancelledBatchIds
			local allFromCancelled, allMatch = true, true
			for i = 1, #session.raw do
				local key = session.raw[i].itemKey
				local id = type(key) == "table" and tonumber(key.itemID) or nil
				if not id or not cancelled[id] then
					allFromCancelled = false
					break
				end
				allMatch = allMatch and Agio.ItemMatch.MatchesWide(cancelled[id], job.text)
			end
			if allFromCancelled and not allMatch then
				Agio.Log("info", "ah", "browse.text.stale", "Late answer of a cancelled multi-term batch ignored", { entries = #session.raw })
				return
			end
			if allFromCancelled then
				-- "linen, copper" cut down to "linen": this can be the late batch or the new answer. Its quotes are live either way, but
				-- it may not hold every item for sale, so no item is listed as unsold because of it.
				job.joined = true
			end
		elseif not job.multi and job.filters and KB.IsStale(session.raw, CatalogIndex(), job.filters) then
			Agio.Log("info", "ah", "browse.category.stale", "Late answer of another category ignored", { entries = #session.raw })
			return
		end
		N.known.lastCancelledBatchIds = nil
		browseAwaiting = false
		local full = session.full
		if job.multi then
			job.multi.batchFull = (session.full == true)
			if job.multi.batchFull then
				job.multi.batchAnswered[job.multi.batchIdx] = true
			end
			full = job.multi.batchFull and (job.multi.batchIdx >= #job.multi.batches)
		end
		KB.Answer(job, session, full)
	end
	end

	-- True while a price refresh of the Buy list, the quick list or the deals runs: its answers are its own.
	function N.PriceRefreshRunning()
		local PR = Agio.MODULES.PriceRefresh
		return PR ~= nil and (PR.IsRunning("buy") or PR.IsRunning("quick") or PR.IsRunning("deals"))
	end

	-- True when the category is the one on screen, listed or on its way: a click on it reads nothing again. A list whose query never
	-- got an answer, or one a text search replaced, is not: the click asks for it.
	function N.IsCategoryListed(id)
		if id == nil or N.listedCatId ~= id or selectedCatId ~= id or GetSearchText() ~= "" or N.browseSearchOn then
			return false
		end
		if browseMode then
			return #browseItems > 0 or N.IsListLoading(0)
		end
		return N.known.job ~= nil and not N.noAnswer
	end

	TriggerLiveSearch = function()
		N.UseModeOrder()
		N.listedCatId = navMode == "categories" and GetSearchText() == "" and selectedCatId or nil
		-- A search that runs now replaces the one the typing was waiting for (see N.ScheduleBrowseSearch).
		N.CancelBrowseDebounce()
		-- Any new query or list choice ends the pages of the list on screen: its late answer is then ignored.
		N.CancelKnownBrowse("query_changed")
		-- Browse mode: the offline index and the mode's own local lists (see TriggerBrowseList); never an auction query.
		if browseMode then
			TriggerBrowseList()
			return
		end
		-- "Más vendidos" is the provider's ranking, read locally: it sends no auction query.
		if navMode == "topsellers" then
			RebuildTopSellerRows()
			RenderItems()
			return
		end
		-- No category selected and no text: show empty list (never auto-load "All items").
		if navMode == "categories" and (not selectedCatId or selectedCatId == "") and GetSearchText() == "" then
			CancelParkedBrowse("query_changed")
			listQueue = {}
			listQueueIdx = 0
			listAccum = {}
			browseAwaiting = false
			N.browseLazy = nil
			browseItems = {}
			itemScrollOffset = 0
			RenderItems()
			return
		end
		if not Agio.AH.Api.IsAvailable() then
			return
		end
		-- The player's new query replaces a parked one.
		CancelParkedBrowse("query_changed")
		listQueue = {}
		listQueueIdx = 0
		listAccum = {}
		browseAwaiting = false
		itemScrollOffset = 0

		local q = GetSearchText()
		if navMode == "categories" then
			-- A text search is global: the category filter applies only to an empty query.
			local flts, impl = Agio.MODULES.ShoppingLists.SearchScope(q, selectedCatFilters, selectedCatImplicitFilter)
			if flts or impl or q ~= "" then
				N.StartPages(flts, impl, q)
			else
				N.browseLazy = nil
				browseItems = {}
				itemScrollOffset = 0
				RenderItems()
			end
			return
		end

	end

	-- The offers the house already knows of an item (the client's cached results, else this visit's last answer) paint at
	-- once, before the select search goes out. Returns true when some were known; the log names the source.
	local function PaintKnownOffers(item)
		local offers, isComm, source = Agio.AH.Query.KnownOffers(item.itemKey, item.isCommodity)
		Agio.Log("info", "ah.buy", "offers.known", "Offers known before the search answers", {
			source = source or "none", offers = #offers,
		})
		if not source then
			return false
		end
		item.offers = offers
		item.isCommodity = isComm
		RenderOffers()
		return true
	end

	SelectItem = function(item, skipSearch, source)
		if N.tourProbe and N.tourProbe.active and not N.tourProbe.internalSelect then
			N.CancelTourProbe("player_action")
		end
		-- The click is timed (OpenTiming): the steps are marked in order below; a click inside a click is part of the outer one.
		local timing = Agio.OpenTiming and Agio.OpenTiming.BeginSelection(source == "lists" and "lists" or (browseMode and "browse" or "buy"))
		local changed = (not selectedItem) or (not item) or (selectedItem.key ~= item.key)
		selectedItem = item
		if changed then
			-- Another item was selected: a parked query for the previous one is dropped, never sent.
			CancelParkedBrowse("selection_changed")
			SearchTiming.CancelOpen("selection_changed")
			if N.offerCheck then N.offerCheck.Begin() end
			N.setOfferNote(nil)
			offerScrollOffset = 0
			ClearHighlights()
			blocks.singleBatch.picks = {}
			blocks.singleBatch.bought = {}
			blocks.singleBatch.gone = {}
			-- Quantity starts empty on every item (or 1 in stacks mode). A refresh of the same item never clears it (below), and
			-- a typed value is never restored for another item.
			blocks.SyncQtyMax()
			quickQtyBox:SetValue(StacksMode() and 1 or 0)
			blocks.ApplyWantedQty(item)
		end
		local known = false
		-- Browse mode: no offer is read or painted (no auction house is open); the offers area says so.
		if item and item.itemKey and not skipSearch and not browseMode then
			known = PaintKnownOffers(item)
		end
		if item and not item.offers then
			item.offers = {}
		end
		if timing then Agio.OpenTiming.MarkSelection(1) end
		-- A selected item is viewed: it keeps its history for 14 days (Agio.History365.MarkViewed).
		if item and Agio.History365 and type(Agio.History365.MarkViewed) == "function" then
			Agio.History365.MarkViewed(item.key or item.id)
		end
		if timing then Agio.OpenTiming.MarkSelection(2) end
		-- Critical path: fire SearchItem immediately before chart redraw. Over known offers the search only shows the
		-- non-blocking "updating" mark; its answer replaces the offers.
		if not skipSearch and not browseMode and item and item.itemKey then
			RunSearchTimed("select", item.itemKey, known and Text("updating_offers") or nil)
		end
		if timing then Agio.OpenTiming.MarkSelection(3) end
		RenderItems()
		if timing then Agio.OpenTiming.MarkSelection(4) end
		RenderOffers()
		if timing then Agio.OpenTiming.MarkSelection(5) end
		if sideChart then sideChart:SetItem(selectedItem) end
		if timing then Agio.OpenTiming.MarkSelection(6) end
		if changed and Agio.Events and type(Agio.Events.Emit) == "function" then
			Agio.Events.Emit("AH_BUY_SELECTION_CHANGED", ItemID(selectedItem))
		end
		if timing then Agio.OpenTiming.MarkSelection(7); Agio.OpenTiming.FinishSelection() end
	end

	RenderOffers = function()
		blocks.SyncQtyMax()
		if browseMode then
			-- Browse mode has no offers column (LayoutColumns): the favourite star is the item's only control, at the left of
			-- the search row (PlaceFavoriteStar), and it shows while an item is selected.
			favToggleBtn:SetShown(selectedItem ~= nil)
			SetFavoriteIcon(favToggleTex, selectedItem ~= nil and IsFavoriteEntry(selectedItem))
			return
		end
		for i = 1, #offerRows do
			offerRows[i]:Hide()
		end
		LayoutCenterTop()
		if not selectedItem then
			SetOffersTitle(Text("buy_pick_title"))
			offersTitle:SetTextColor(1, 1, 1, 0.75)
			LayoutOfferArea(false)
			if offersScrollBar then
				offersScrollBar:SetRange(0, visibleOfferRows)
				offersScrollBar:SetOffset(0, true)
			end
			blocks.ShowEmpty(true)
			return
		end
		blocks.ShowEmpty(false)
		selectedItem.offers = selectedItem.offers or {}
		-- Drop stale visual marks when the offers were refreshed (e.g. a purchase).
		if leftHighlight and OfferIndex(selectedItem.offers, leftHighlight) <= 0 then
			leftHighlight = nil
		end
		-- Revalidate the wheel batch against the fresh list: prices change between searches, so the
		-- target is found again by its UNIT price anywhere in the list. If it is gone (or no row is
		-- profitable any more) the batch and the stale Cantidad it wrote are cleared together.
		if lotBatch then
			local oldValue = lotBatch.lastValue
			if lotBatch.itemKey ~= selectedItem.key then
				lotBatch = nil
			elseif lotBatch.single then
				local last, group = Agio.MODULES.BuyLot.TargetGroup(selectedItem.offers, lotBatch.targetPrice, lotBatch.variant)
				lotBatch.last, lotBatch.group = last, group
				if last <= 0 then
					lotBatch = nil
				end
			else
				local target = nil
				for i = 1, #selectedItem.offers do
					local unit = math.floor(tonumber(selectedItem.offers[i].unitPrice or selectedItem.offers[i].price) or 0)
					if unit == lotBatch.targetPrice then
						target = i
						break
					end
				end
				if target then
					lotBatch.last = target
				else
					lotBatch = nil
				end
			end
			if not lotBatch and oldValue and oldValue > 0
				and flipQtyInput:GetValue() == oldValue then
				flipQtyInput:SetValue(0)
			end
		end
		local activeBatch = CurrentBatch()
		if activeBatch and not (lotBatch and lotBatch.single) and not flipQtyInput:HasFocus() then
			local current = flipQtyInput:GetValue()
			-- The batch's number in the field's unit: its units, or in stacks mode its whole stacks (FieldValueOf).
			local value = activeBatch.units > 0 and FieldValueOf(activeBatch) or nil
			if activeBatch.units > 0 then
				if value and current ~= value then
					flipQtyInput:SetValue(value)
				end
			elseif lotBatch and lotBatch.lastValue and current == lotBatch.lastValue then
				-- The batch stopped being profitable after a refresh: drop the value it wrote.
				flipQtyInput:SetValue(0)
			end
			if lotBatch then
				lotBatch.lastValue = value
			end
		end
		-- The advisor is informational only: no buttons live in it.
		local offers = selectedItem.offers
		local r, g, b = Theme.QualityColor(selectedItem.quality)
		SetOffersTitle(selectedItem.name or "")
		offersTitle:SetTextColor(r, g, b, 1)

		local isFav = IsFavoriteEntry(selectedItem)
		SetFavoriteIcon(favToggleTex, isFav)

		local summary, warned = LotSummary()
		if not summary then
			summary, warned = SelectionSummary()
		end
		if summary then
			-- Emerald for a normal batch; the whole bar turns red with a warning (the price over the limit, or
			-- the wallet share) so it is visible without reading the line.
			local bg, edge = Agio.UI.OfferGrid.AdvisorBarColors(warned == true)
			Agio.Theme.Color(flipBg, "fill", bg[1], bg[2], bg[3], bg[4] or 0.13)
			Agio.Theme.Color(flipBorderTop, "line", edge[1], edge[2], edge[3], edge[4] or 0.85)
			LayoutOfferArea(true)
			flipSummary:SetText(summary)
		else
			LayoutOfferArea(false)
		end

		local PE = Agio.PriceEngine
		local pe = PE and PE.GetPrice(selectedItem.key or selectedItem.id) or nil
		-- The % MKT column compares with the market value only (GetReference market, tag "typical"): a lowest standing in
		-- for it is never shown, so the % is never computed against itself.
		local mktCopper, _, mktTag = PE.GetReference(selectedItem.key or selectedItem.id,
			{ market = true, house = Agio.AH.GetOpenHouseKey() })
		local marketPrice = (mktTag == "typical" and mktCopper) or 0
		local histPrice = (pe and pe.longTerm) or 0
		local vendorSell = (pe and pe.vendorSell) or 0
		local visibleCols = OfferColumns.GetVisible()
		local profitLast = ProfitLastRow(offers, activeBatch and activeBatch.last > 0 and activeBatch.last or nil)
		-- Rows 1..profitLast resell at the target row's unit price
		-- after the house cut (BuyLot.ProfitBatch), not at the market value.
		local targetOffer = profitLast > 0 and offers[profitLast] or nil
		local targetPrice = targetOffer and math.floor(tonumber(targetOffer.unitPrice or targetOffer.price) or 0) or 0

		local totalOffers = #offers
		N.syncOfferNote(totalOffers)
		OFFER_ROW_H = Theme.Num("rowh") or 30
		visibleOfferRows = math.max(1, math.floor((rowsBox:GetHeight() or 280) / OFFER_ROW_H))
		local maxOfferOff = math.max(0, totalOffers - visibleOfferRows)
		if offerScrollOffset > maxOfferOff then offerScrollOffset = maxOfferOff end
		if offerScrollOffset < 0 then offerScrollOffset = 0 end
		if offersScrollBar then
			offersScrollBar:SetRange(totalOffers, visibleOfferRows)
			offersScrollBar:SetOffset(offerScrollOffset, true)
		end
		local rightPad = (offersScrollBar and totalOffers > visibleOfferRows) and -OFFER_SCROLL_W or 0

		local cumQty = 0
		for pre = 1, math.min(offerScrollOffset, totalOffers) do
			cumQty = cumQty + (tonumber(offers[pre].qty) or 1)
		end

		for slot = 1, math.min(visibleOfferRows, totalOffers) do
			local idx = slot + offerScrollOffset
			local offer = offers[idx]
			if not offer then break end
			cumQty = cumQty + (tonumber(offer.qty) or 1)
			local row = offerRows[slot]
			if not row then
				row = CreateFrame("Button", nil, rowsBox)
				---@cast row AHBuyOfferRow
				row:SetHeight(OFFER_ROW_H)
				row:RegisterForClicks("LeftButtonUp", "MiddleButtonUp")
				row._bg = row:CreateTexture(nil, "BACKGROUND")
				row._bg:SetAllPoints()
				row._bar = row:CreateTexture(nil, "ARTWORK")
				row._bar:SetWidth(3)
				row._bar:SetPoint("TOPLEFT", 0, 0)
				row._bar:SetPoint("BOTTOMLEFT", 0, 0)
				row._rule = row:CreateTexture(nil, "ARTWORK")
				row._rule:SetHeight(1)
				row._rule:SetPoint("BOTTOMLEFT", 0, 0)
				row._rule:SetPoint("BOTTOMRIGHT", 0, 0)
				Agio.Theme.Color(row._rule, "rule", 1, 1, 1, 1)
				row._cells = {}
				row._view = CreateFrame("Frame", nil, row)
				row._view:SetClipsChildren(true)
				-- The prototype's .bt sm button: 24 px tall.
				row._buy = Agio.UI.OfferGrid.CreateBuyButton(row._view, 0, 24)
				if row._buy._label and row._buy._label.SetWordWrap then
					row._buy._label:SetWordWrap(false)
				end
				if row._buy._label and row._buy._label.SetJustifyH then
					row._buy._label:SetJustifyH("CENTER")
				end
				-- The offer rows drag the item of the view (the selected one, read at drag time).
				Agio.UI.ItemDrag.BindSource(row, function()
					local id = ItemID(selectedItem)
					if not id then return nil end
					return id, { kind = "ah" }
				end)
				row:SetScript("OnEnter", function(self)
					if selectedItem and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
						Agio.Kit.ShowItemTooltip(self, selectedItem)
					end
				end)
				row:SetScript("OnLeave", function()
					if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
						Agio.Kit.HideItemTooltip()
					end
				end)
				offerRows[slot] = row
			end

			row:ClearAllPoints()
			row:SetHeight(OFFER_ROW_H)
			row:SetPoint("TOPLEFT", rowsBox, "TOPLEFT", 0, -((slot - 1) * OFFER_ROW_H))
			row:SetPoint("TOPRIGHT", rowsBox, "TOPRIGHT", rightPad, -((slot - 1) * OFFER_ROW_H))

			local unitProfit = activeBatch and activeBatch.rows[idx] or nil
			-- In a single-auction batch every auction at the target price is the target.
			local isTarget = activeBatch ~= nil and (activeBatch.last == idx
				or (lotBatch ~= nil and lotBatch.group ~= nil and lotBatch.group[idx] == true))
			local inLotRange = unitProfit ~= nil
			local highlighted = (leftHighlight == offer)
			local acc = Theme.Token("acc")
			if highlighted then
				Agio.Theme.Color(row._bg, "fill", ROW_COLOR_SELECT[1], ROW_COLOR_SELECT[2], ROW_COLOR_SELECT[3], 0.30)
				Agio.Theme.Color(row._bar, "line", ROW_COLOR_SELECT[1], ROW_COLOR_SELECT[2], ROW_COLOR_SELECT[3], 1)
			elseif isTarget then
				-- The clicked row is the resale target: highlighted like the Sell radar target.
				Agio.Theme.Color(row._bg, "fill", acc[1], acc[2], acc[3], 0.22)
				Agio.Theme.Color(row._bar, "line", acc[1], acc[2], acc[3], 1)
			elseif inLotRange then
				Agio.Theme.Color(row._bg, "fill", ROW_COLOR_LOT[1], ROW_COLOR_LOT[2], ROW_COLOR_LOT[3], 0.18)
				Agio.Theme.Color(row._bar, "line", ROW_COLOR_LOT[1], ROW_COLOR_LOT[2], ROW_COLOR_LOT[3], 1)
			else
				Agio.Theme.Stripe(row._bg, idx % 2 == 0, 0.22, 0.10)
				Agio.Theme.Color(row._bar, "line", 0, 0, 0, 0)
			end

			local flipMark = nil
			if isTarget then
				flipMark = { role = "target" }
			elseif unitProfit then
				flipMark = { role = "profit", unitProfit = unitProfit }
			end
			local ctx = {
				offer = offer,
				marketPrice = marketPrice,
				histPrice = histPrice,
				vendorSell = vendorSell,
				cumQty = cumQty,
				-- FLIP shows "Objetivo" on the target row and P_net - unitPrice on the profitable rows.
				flipMark = flipMark,
				targetPrice = activeBatch and activeBatch.targetPrice or nil,
			}
			local profit = (idx <= profitLast) and RowProfit(offer, targetPrice) or nil
			for j = 1, #visibleCols do
				local cell = row._cells[j]
				if not cell then
					cell = Theme.CreateText(j == 1 and row or row._view, "text", 12)
					cell:SetWordWrap(false)
					row._cells[j] = cell
				end
				cell:SetText(OfferCellText(visibleCols[j].key, offer, ctx, profit))
			end

			row:SetScript("OnClick", function(_, btn)
				if not selectedItem then
					return
				end
				if btn == "MiddleButton" or btn == "MiddleButtonUp" then
					ToggleLotRange(offer)
					RenderOffers()
					return
				end
				if btn == "LeftButton" or btn == "LeftButtonUp" then
					-- Simple one-row highlight; it never changes Cantidad and never touches the FLIP target.
					leftHighlight = offer
					RenderOffers()
				end
			end)

			row._buy:Show()
			-- The button only renders the state of this offer's purchase (BuyCoordinator); it keeps none of its own.
			-- A row without a buyout is not purchasable: the button is dimmed and inert, and the bridge would abort anyway
			-- (Agio never places a bid). OfferGrid renders that together with the waiting state of the purchase.
			Agio.UI.OfferGrid.BindBuyButton(row._buy, Agio.MODULES.BuyValidation.OfferKey(offer), offer.hasBuyout ~= false)
			-- The purchase of this row's Comprar. Its requests never depend on a previous left click (see the handler below).
			local function buyRowClick()
				if not selectedItem then
					return
				end
				if offer.hasBuyout == false then
					return
				end
				-- Inside an active single-auction batch (owner rule, docs/spec/03 "Single-auction batch") a click on a row of the range
				-- 1..N buys the cheapest green auction of the range, never the clicked row by itself. A second click on a quoted row
				-- (Quick) confirms the auction it quoted, even when the list changed in between: the live check decides.
				local rowIndex = OfferIndex(offers, offer)
				if lotBatch and lotBatch.single and lotBatch.itemKey == selectedItem.key and rowIndex > 0 and rowIndex <= lotBatch.last then
					local key = BV.OfferKey(offer)
					local quoted = blocks.singleBatch.picks[key]
					local pending = Agio.MODULES.BuyCoordinator.GetButtonState(key) == Agio.Enums.BuyButtonState.PENDING_CONFIRM
					local copy = quoted
					if not (quoted and pending) then
						local pick, left = Agio.MODULES.BuyLot.PickBatchRow(offers, lotBatch.last, blocks.singleBatch.bought)
						if not pick then
							AhToast(BV.Text("toast_batch_no_green"), "warn")
							return
						end
						copy = {}
						for k, v in pairs(pick) do
							copy[k] = v
						end
						copy.qty = left
						copy.stateKey = key
						blocks.singleBatch.picks[key] = copy
					end
					local auctionID, itemKey = copy.auctionID, selectedItem.key
					executePurchase({ source = "buy", item = selectedItem, offer = copy, qty = 1, onDone = function()
						-- A commodity row of a non-stackable item may carry no auctionID: there is no auction to count.
						if auctionID then
							blocks.singleBatch.bought[auctionID] = (blocks.singleBatch.bought[auctionID] or 0) + 1
						end
						AfterPurchaseDone()
						blocks.singleBatch.TakeBought(itemKey, auctionID)
					end, onEnd = function(purchased, reason)
						if not purchased then
							blocks.singleBatch.Failed(itemKey, reason)
						end
					end })
					return
				end
				-- The purchase route follows the OFFER, not only maxStack. An item auction
				-- (`isCommodity == false`) is one atomic lot bought outright at its whole-stack
				-- buyout: it must never be sent through the commodity purchase. This also covers
				-- an item whose maxStack is still unresolved, which used to fall into the
				-- commodity path and fail (or fire a bogus "price changed" alert).
				-- In stacks mode an item listing is bought by the typed number of listings instead (see the plan below).
				-- The unit this purchase counts: units, max or stacks (BuyValidation.QtyUnit, the saved preference).
				local unit = BV.QtyUnit(selectedItem)
				local singleRow = BV.IsSingleAuctionRow(selectedItem, offer)
				if singleRow or (offer.isCommodity == false and unit ~= "stacks") then
					-- Exact row: never replaced by the cheapest offer and never split. A single-auction row (#57) always buys
					-- ONE piece per click: its offer quantity is ignored (non-stackable items are never bought whole-row).
					-- A stackable item auction in units or max buys its own auction (its whole row).
					local rowQty = singleRow and 1 or (offer.qty or 1)
					executePurchase({ source = "buy", item = selectedItem, offer = offer, qty = rowQty, onDone = AfterPurchaseDone })
					return
				end
				-- Stackable commodities: cheapest-first, from the typed Cantidad (an empty field is a refusal, see below). An active
				-- lot (the middle click) always buys only its profitable units, in every mode, even when the clicked row is the lot's
				-- target itself.
				-- The typed quantity is in the field's unit (units, or whole stacks in stacks mode). An active lot (the middle click)
				-- always buys only its profitable amount, in every mode, even when the clicked row is the lot's target itself; its
				-- amount is written in the field's unit too.
				-- Max never reads the field: PlanRow buys every unit up to the clicked row. A lot's number is units (or stacks), so a
				-- lot in Max mode buys its units.
				local typed = flipQtyInput:GetValue()
				local rawText = flipQtyInput.editBox and flipQtyInput.editBox:GetText() or ""
				local wanted = typed > 0 and tostring(typed) or (BV.Trim(rawText):match("^0+$") and "0" or "")
				local batch = CurrentBatch()
				if batch and batch.units > 0 then
					local value = FieldValueOf(batch)
					if value then
						wanted = tostring(value)
						if unit == "max" then
							unit = "units"
						end
					end
				end
				local quick = Agio.MODULES.BuyCoordinator.ReadMode(offer) == Agio.Enums.BuyMode.GOBLIN
				-- The clicked row's unit price is the hard ceiling: only what is on sale at that price or below is bought.
				-- A middle-click batch keeps its own target price as the ceiling, so the lot is never cut by clicking a
				-- cheaper row's Comprar.
				local ceiling = (batch and batch.targetPrice)
					or math.floor(tonumber(offer.unitPrice or offer.price) or 0)
				local plan, reason = Agio.MODULES.BuyCoordinator.PlanRow(selectedItem, offer, offers, wanted, unit, ceiling)
				if not plan then
					if reason == Agio.Enums.BuyValidation.STACK_UNKNOWN then
						-- Stacks mode and the stack size is not known yet: nothing is bought, the client answers in a moment.
						AhToast(BV.Text("toast_stack_unknown"), "warn")
						return
					end
					-- A refusal: nothing is bought. Ask Mode shows its modal, Quick a toast.
					local Valid = Agio.Enums.BuyValidation
					local refusalKey = reason == Valid.QTY_REQUIRED and Valid.QTY_REQUIRED or reason == Valid.EMPTY and "qty_zero" or "no_offers"
					ShowQuantityRefusal(refusalKey, quick)
					return
				end
				if plan.listings then
					-- Stacks mode, item listings: one listing is one stack, bought whole, the cheapest of the plan. One PlaceBid per
					-- click, so buying N listings takes N clicks.
					if plan.partial then
						AhToast(BV.Text("toast_partial_stacks", plan.stacks, plan.wantedStacks), "warn")
					end
					local purchase = BV.WithStacks(plan.lots[1].offer, 1, BV.StackSize(selectedItem))
					executePurchase({ source = "buy", item = selectedItem, offer = purchase, qty = purchase.qty or 1, onDone = AfterPurchaseDone })
					return
				end
				-- A plan that reaches a single item auction cannot be sent as a commodity purchase: refuse it, never buy a
				-- different quantity than the one typed.
				for _, lot in ipairs(plan.lots or {}) do
					if lot.offer and lot.offer.isCommodity ~= true then
						ShowQuantityRefusal("qty_not_aligned", quick)
						return
					end
				end
				if plan.partial then
					if plan.stackSize then
						if (plan.remainderUnits or 0) > 0 then
							AhToast(BV.Text("toast_partial_stacks_rem", plan.stacks, plan.remainderUnits, plan.wantedStacks), "warn")
						else
							AhToast(BV.Text("toast_partial_stacks", plan.stacks, plan.wantedStacks), "warn")
						end
					else
						AhToast(BV.Text("toast_partial", plan.units, plan.wanted), "warn")
					end
				end
				local exactStacks = (not plan.remainderUnits or plan.remainderUnits == 0) and plan.stacks or nil
				local sweepOffer = {
					id = "rowplan:" .. tostring(offer.id or offer.auctionID or idx),
					itemID = selectedItem.id,
					itemKey = selectedItem.itemKey,
					price = plan.maxUnitPrice,
					qty = plan.units,
					isCommodity = true,
					isFlipSweep = true,
					hasBuyout = true,
					maxTotalCost = plan.cost,
					-- Stacks mode: the stacks this purchase makes, for the confirmation text (nil in units mode or partial remainder).
					stackCount = exactStacks,
					stackSize = exactStacks and plan.stackSize or nil,
					-- The row's own button shows the state of this purchase.
					stateKey = Agio.MODULES.BuyValidation.OfferKey(offer),
				}
				-- A purchase keeps the list's rows; its next page waits while the purchase holds the gate (issue #231).
				executePurchase({ source = "buy", item = selectedItem, offer = sweepOffer, qty = plan.units, onDone = AfterPurchaseDone })
			end

			row._buy:SetScript("OnClick", function()
				if not selectedItem then
					return
				end
				-- The Comprar button selects its row as a left click does, so the quote shows what this click buys even when no row
				-- was selected before. A highlight only: the purchase reads no selection.
				leftHighlight = offer
				buyRowClick()
				-- Rendered only after the purchase call: RenderOffers can change the quantity state, so it never runs before it.
				RenderOffers()
			end)

			row:Show()
		end
		LayoutOfferColumns()
	end

	-- One row of the item list: the star, the icon and the name; on the right the price and, in "Más vendidos", the
	-- % Mkt and the circle-slash button that hides the item (in its hidden view, the restore button instead).
	local function CreateItemRow(slot)
		local btn = CreateFrame("Button", nil, N.itemsBox)
		---@cast btn AHBuyItemRow
		btn:SetHeight(ITEM_ROW_H - 1) -- 1 px between two rows
		Agio.UI.OfferGrid.BindListRow(btn, true)
		-- The favorite ribbon: the shared component (FavoriteRibbon), also used by Vender and the Favoritos list.
		Agio.UI.FavoriteRibbon.Create(btn)
		-- The icon sits in the prototype's 24 px .ico box: a 1 px frame around the 22 px picture (the picture is a child of the box,
		-- so the box's fill does not cover it).
		btn._icoBox = CreateFrame("Frame", nil, btn)
		btn._icoBox:SetSize(ITEM_ICON_BOX, ITEM_ICON_BOX)
		btn._icoBox:SetPoint("LEFT", btn, "LEFT", ITEM_ROW_PAD, 0)
		btn._ico = btn._icoBox:CreateTexture(nil, "ARTWORK")
		btn._ico:SetSize(ITEM_ICON_BOX - 2, ITEM_ICON_BOX - 2)
		btn._ico:SetPoint("CENTER", btn._icoBox, "CENTER", 0, 0)
		btn._ico:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		Theme.PaintItemIcon(btn._icoBox, nil, btn._ico)
		btn._name = Theme.CreateText(btn, "text", 11) -- the prototype's .ah-li name, 12 px
		btn._name:SetPoint("LEFT", btn._icoBox, "RIGHT", ITEM_NAME_GAP, 0)
		btn._name:SetJustifyH("LEFT")
		btn._name:SetWordWrap(false)
		btn._tipHit = CreateFrame("Frame", nil, btn)
		btn._tipHit:SetPoint("TOPLEFT", btn._icoBox, "TOPLEFT", 0, 2)
		btn._tipHit:SetPoint("BOTTOMRIGHT", btn._name, "BOTTOMRIGHT", 0, -2)
		btn._tipHit:EnableMouse(true)
		btn._tipHit:SetScript("OnEnter", function(self)
			local item = btn._item
			if item and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
				Agio.Kit.ShowItemTooltip(self, item)
			end
		end)
		btn._tipHit:SetScript("OnLeave", function()
			if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
				Agio.Kit.HideItemTooltip()
			end
		end)
		btn._tipHit:SetScript("OnMouseUp", function(_, mouseBtn)
			if mouseBtn == "LeftButton" and btn._item and btn._selectable and not Agio.UI.ItemDrag.JustDragged() then
				SelectItem(btn._item, false)
			end
		end)
		-- The overlay covers the icon and the name, so it is the drag source of those (the row's own drag never gets the press).
		Agio.UI.ItemDrag.BindSource(btn._tipHit, function()
			local id = ItemID(btn._item)
			if not id then return nil end
			return id, { kind = "ah" }
		end)
		btn._price = Theme.CreateText(btn, "dim") -- .ah-li .p, 12 px
		btn._pct = Theme.CreateText(btn, "text", 11) -- .ah-li .pc, 12 px
		btn._pct:SetJustifyH("RIGHT")
		btn._pct:SetWordWrap(false)
		-- The favorite ribbon sits over the corner of the icon: a favorite always shows it, filled; any other item shows it
		-- empty while the pointer is over its row (the prototype's .ah-fv).
		btn._favBtn:SetPoint("CENTER", btn._icoBox, "TOPLEFT", 6, -6)
		btn._favBtn:SetFrameLevel(btn._tipHit:GetFrameLevel() + 2)
		function btn:ShowStar()
			Agio.UI.FavoriteRibbon.Show(self)
		end
		local function ShowStar()
			btn:ShowStar()
		end
		btn:HookScript("OnEnter", ShowStar)
		btn:HookScript("OnLeave", ShowStar)
		btn._tipHit:HookScript("OnEnter", ShowStar)
		btn._tipHit:HookScript("OnLeave", ShowStar)
		btn._favBtn:HookScript("OnLeave", ShowStar)
		btn._hideBtn = Agio.Kit.CreateIgnoreButton(btn, COLUMN.ICON, NavText("top_hide_tip"), nil, COLUMN.ICON_OPTS)
		btn._hideBtn:Hide()
		btn._restoreBtn = Agio.Kit.CreateIgnoreButton(btn, COLUMN.ICON, NavText("top_restore_tip"), nil, {
			iconName = "eye", iconSize = 12, restAlpha = 0.6,
		})
		btn._restoreBtn:Hide()
		btn:RegisterForClicks("LeftButtonUp")
		Agio.UI.ItemDrag.BindSource(btn, function(self)
			local id = ItemID(self._item)
			if not id then return nil end
			return id, { kind = "ah" }
		end)
		itemButtons[slot] = btn
		return btn
	end

	-- True while the house has no Full Scan and no market data. With no house open it is the player's own.
	function N.NeedsFirstScan()
		local engine = Agio.MODULES.SniperEngine
		local house = Agio.AH.GetOpenHouseKey() or Agio.AH.PlayerHouseKey()
		return house ~= nil and engine ~= nil and engine.GetDataNotice(house) == "first"
	end

	-- The empty state of the item list (its text and its icon): nil when it has rows. A category list with no category
	-- picked, and no text typed, asks the player to pick one.
	local function ItemsEmptyText(total, topMode, hiddenView)
		if total > 0 then
			return nil
		end
		-- While another house's Top sellers ranking warms up, show the loading label instead of an empty state.
		if topMode and not hiddenView and N.topRankingWaiting then
			return nil
		end
		-- No Full Scan yet and no market data: the list has nothing to show until the first one.
		-- Wait for the browse index to finish building before showing it (no flash).
		local buildingBrowse = browseMode and navMode == "categories" and type(selectedCatFilters) == "table" and CatalogIndex() == nil
		if not buildingBrowse and (browseMode or (topMode and not hiddenView and topRankingSize == 0)) and N.NeedsFirstScan() then
			return NavText(browseMode and "empty_no_scan_browse" or "empty_no_scan"), "bag"
		end
		-- Browse text search (#158): nothing matches once the search has answered; while it runs the list stays empty.
		if browseMode and N.browseSearchOn then
			if N.browseSearchDone then
				return NavText("empty_search_none"), "bag"
			end
			return nil
		end
		if navMode == "categories" and (not selectedCatId or selectedCatId == "") and GetSearchText() == "" then
			return NavText("empty_pick_category"), "bag"
		end
		-- The list of the house ended with no row: it did not answer, no name matches, or nothing of the category is for sale.
		if navMode == "categories" and not browseMode and Agio.AH.Api.IsAvailable() then
			if N.noAnswer then
				return NavText("empty_no_answer"), "bag"
			end
			if GetSearchText() ~= "" then
				return N.known.job and NavText("empty_search_none") or nil, "bag"
			end
			if type(selectedCatFilters) == "table" then
				return NavText("empty_category_none"), "bag"
			end
		end
		if not topMode then
			return nil
		end
		if hiddenView then
			return NavText("empty_hidden"), "eyeoff"
		end
		if topRankingSize == 0 then
			return NavText("empty_no_market"), "bag"
		end
		return NavText("empty_all_hidden"), "eyeoff"
	end

	RenderItems = function()
		N.UseModeOrder()
		ITEM_ROW_H = Agio.UI.BuyNavPanel.ItemRowH()
		page.Layout()
		local topMode = navMode == "topsellers"
		local hiddenView = topMode and topHidden
		N.UpdateModeSubBar()
		N.visibleItemRows = N.CalcBoxRows(N.itemsBox, ITEM_ROW_H, N.visibleItemRows * ITEM_ROW_H + 2)
		local shown, total
		if hiddenView then
			shown, total = hiddenTopRows, #hiddenTopRows
		elseif N.browseLazy and itemOrder == N.browseLazy.order then
			total = #N.browseLazy.hits
			local last = itemScrollOffset + N.visibleItemRows
			if revealSelection then
				-- The rows are built down to the selected one, which is brought into the window below.
				last = math.max(last, Agio.MODULES.ItemListSort.IndexOf(N.browseLazy.hits, selectedItem) + N.visibleItemRows)
			end
			N.MaterializeLazyRows(math.min(total, math.max(BROWSE_CHUNK, last)))
			shown = N.browseLazy.rows
		else
			shown = DisplayedItems()
			total = #shown
		end
		N.SyncItemOrder(itemOrder)
		local loading = N.IsListLoading(total)
		if loading then
			shown, total = {}, 0
		end
		N.SetItemsLoading(loading)
		if revealSelection and not loading then
			revealSelection = false
			itemScrollOffset = Agio.MODULES.ItemListSort.ScrollOffset(
				Agio.MODULES.ItemListSort.IndexOf(shown, selectedItem), itemScrollOffset, N.visibleItemRows, total)
		end
		local maxOffset = math.max(0, total - N.visibleItemRows)
		if itemScrollOffset > maxOffset then itemScrollOffset = maxOffset end
		if itemScrollOffset < 0 then itemScrollOffset = 0 end

		local hasScroll = N.itemsScrollInd:Update(total, N.visibleItemRows, itemScrollOffset)
		N.SetItemsScrolled(hasScroll)
		local cols = N.Columns(topMode, Agio.UI.BuyNavPanel.HasPct(shown))
		local emptyText, emptyIcon = nil, nil
		if not loading then
			emptyText, emptyIcon = ItemsEmptyText(total, topMode, hiddenView)
		end
		N.shownItemsEmpty = emptyText -- the text the empty state shows last (read by the tests)
		N.SetItemsEmpty(emptyText, emptyIcon)

		-- The hover of a row under the mouse belongs to the row it shows now: the frame's leave runs before the repaint.
		N.HoverItemRows(false)
		for i = 1, #itemButtons do
			itemButtons[i]:Hide()
		end
		local drawn = {}
		-- One row more than the ones that fit whole: the box cuts it, as the prototype's scrolled list does.
		for slot = 1, N.visibleItemRows + 1 do
			local idx = slot + itemScrollOffset
			local it = shown[idx]
			if not it then break end
			local btn = itemButtons[slot] or CreateItemRow(slot)
			btn._item = it
			btn._selectable = not hiddenView
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", N.itemsBox, "TOPLEFT", cols.rowLeft, -((slot - 1) * ITEM_ROW_H))
			btn:SetPoint("TOPRIGHT", N.itemsBox, "TOPRIGHT", cols.rowRight, -((slot - 1) * ITEM_ROW_H))

			local isSel = (not hiddenView) and selectedItem and selectedItem.key == it.key
			-- A list row as a table row: its stripe, its hover, and the selected row's accent tint and bar (prototype .ah-li).
			Agio.UI.OfferGrid.PaintListRow(btn, idx % 2 == 0, isSel and true or false)

			btn._favAllowed = not hiddenView
			btn._favOn = btn._favAllowed and IsFavoriteEntry(it)
			btn:ShowStar()
			if hiddenView then
				btn:SetScript("OnClick", nil)
			else
				Agio.UI.OfferGrid.PaintFavoriteMark(btn, btn._favOn)
				btn._favBtn:SetScript("OnClick", function()
					ToggleItemFavorite(it)
					RenderItems()
					RenderOffers()
				end)
				btn:SetScript("OnClick", function()
					SelectItem(it, false)
				end)
			end

			btn._ico:SetTexture((it.icon and it.icon ~= 0) and it.icon or 134400)
			local r, g, b = Theme.QualityColor(it.quality)
			Theme.PaintItemIcon(btn._icoBox, it.quality)
			-- Only the name and the price: the stock on the auction house is not shown in the list.
			btn._name:SetText(it.name or "")
			btn._name:SetTextColor(r, g, b, 1)
			local price = ListPrices.Shown(it, liveMins)
			btn._price:SetText(price > 0 and Agio.Money.FormatCompact(price) or "")
			btn._price:SetShown(not hiddenView)
			btn._pct:SetShown(not hiddenView)
			local pctText = OfferColumns.FormatPctColor(price, it.marketPrice) or ""
			btn._pct:SetText(pctText)
			btn._hideBtn:SetShown(topMode and not hiddenView)
			btn._restoreBtn:SetShown(hiddenView)

			-- The right-hand columns, from the right edge inwards, at the offsets of N.Columns (the header line uses the
			-- same ones). The name takes the rest, its width is measured.
			local edge = -cols.priceX
			if hiddenView then
				btn._restoreBtn:ClearAllPoints()
				btn._restoreBtn:SetPoint("RIGHT", btn, "RIGHT", cols.iconX, 0)
				edge = -cols.iconX + COLUMN.ICON + 6
				btn._restoreBtn:SetScript("OnClick", function()
					Agio.Config.UnhideTopSeller(it.id)
					RebuildTopSellerRows()
					RenderItems()
				end)
			else
				btn._pct:ClearAllPoints()
				btn._pct:SetPoint("RIGHT", btn, "RIGHT", cols.pctX, 0)
				if topMode then
					btn._hideBtn:ClearAllPoints()
					btn._hideBtn:SetPoint("RIGHT", btn, "RIGHT", cols.iconX, 0)
					btn._hideBtn:SetScript("OnClick", function()
						local wasSelected = selectedItem and selectedItem.key == it.key
						Agio.Config.HideTopSeller(it.id, it.name)
						RebuildTopSellerRows()
						if wasSelected then
							SelectItem(nil)
						else
							RenderItems()
						end
					end)
				end
				btn._price:ClearAllPoints()
				btn._price:SetPoint("RIGHT", btn, "RIGHT", cols.priceX, 0)
				edge = Agio.UI.BuyNavPanel.NameEdge(cols, topMode,
					price > 0 and (Theme.MeasureText(btn._price, 52) or 52) or 0,
					pctText ~= "" and (Theme.MeasureText(btn._pct, COLUMN.PCT_W) or COLUMN.PCT_W) or 0)
			end
			btn._name:ClearAllPoints()
			btn._name:SetPoint("LEFT", btn._icoBox, "RIGHT", ITEM_NAME_GAP, 0)
			btn._name:SetPoint("RIGHT", btn, "RIGHT", -edge, 0)
			-- The name is cut with an ellipsis to the room between the icon and the price columns (a text scale change
			-- must not run it over the price): the room is read at the row's width once the row has one.
			local room = (btn:GetWidth() or 0) - edge - (ITEM_ROW_PAD + (btn._icoBox:GetWidth() or 0) + ITEM_NAME_GAP)
			if room > 0 then
				Agio.Theme.Text.Fit(btn._name, it.name or "", room)
			end
			btn:Show()
			drawn[slot] = { row = btn, key = it.key }
		end
		N.orderFade = N.orderFade or Agio.UI.OfferGrid.NewOrderFade()
		N.orderFade.Drawn(table.concat({ navMode, tostring(selectedCatId), GetSearchText(), itemOrder, itemScrollOffset, tostring(hiddenView) }, "|"), drawn)
		-- After the repaint, the row now under the mouse gets its enter again (no stale hover or tooltip, issue #231).
		N.HoverItemRows(true)
		-- Near the end of the rows of the house, the next page is asked.
		local job = N.known.job
		if job and #browseItems > 0 and total - itemScrollOffset - N.visibleItemRows <= N.PAGE_AHEAD_ROWS and root:IsShown() then
			Agio.MODULES.KnownBrowse.More(job)
		end
	end

	-- The order menu picked an order: save it in the Auction House layout, draw it and bring the selected row into the window.
	ApplyItemOrder = function(key)
		itemOrder = ValidOrderKey(key)
		if Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah", { itemOrder = itemOrder })
		end
		N.savedItemOrder = itemOrder
		N.UseModeOrder()
		N.SyncItemOrder(itemOrder)
		local lazy = N.browseLazy
		local job = N.known.job
		if job and navMode == "categories" and not browseMode then
			if Agio.MODULES.KnownBrowse.HasMore(job) and job.byName ~= N.OrdersByName() then
				-- The house has more pages, in another order: it is asked again from its first one.
				TriggerLiveSearch()
				return
			end
			-- The rows on screen are ordered as one list; the pages still to come go after them.
			for i = 1, #browseItems do
				if browseItems[i].listPage ~= "known" then
					browseItems[i].listPage = 1
				end
			end
		elseif lazy and lazy.listed then
			-- The known items are ordered again and load in parts.
			local limit = browseMode and #lazy.listed or Agio.MODULES.BrowseIndex.MAX_RESULTS
			N.OrderHits(N.FirstHits(lazy.listed, limit), function(ordered, orderedTo)
				if N.browseLazy ~= lazy then
					return
				end
				for i = 1, math.max(#lazy.hits, #ordered) do
					lazy.hits[i] = ordered[i]
					lazy.rows[i] = nil
				end
				lazy.order, lazy.orderedTo = itemOrder, orderedTo
				itemScrollOffset = 0
				revealSelection = true
				RenderItems()
			end, true)
			return
		end
		if lazy and itemOrder ~= lazy.order then
			N.MaterializeLazyRows(#lazy.hits)
		end
		revealSelection = true
		RenderItems()
	end

	-- The categories the Categories list offers: the auction house's own while a house is open, and in browse mode the categories
	-- built from the items Agio knows (BrowseIndex.BuildCategories), kept for as long as the index and its names are the same.
	local browseTree, browseTreeKey = {}, nil
-- The client's category list last kept for the browse mode (false: none yet in this window).
	---@type table|boolean
	local keptCategorySource = false
	-- While a house is open its tree is the client's, and it is kept for the browse mode (BrowseIndex.KeepCategoryTree). In browse
	-- mode the tree is the live one when this session has it, else the kept copy of the same language, else the index's tree
	-- (BrowseIndex.PickCategoryTree, issue #266).
	local function CategoryTree()
		local BI = Agio.MODULES.BrowseIndex
		local live = Agio.AH.Query.GetCategories() or {}
		if not browseMode then
			-- The client's tree is rebuilt on each call: it is kept only when the client's category list itself changed.
			local source = _G.AuctionCategories
			if #live > 0 and source ~= keptCategorySource then
				keptCategorySource = source
				BI.KeepCategoryTree(live, BI.ClientTag())
			end
			return live
		end
		if #live > 0 then
			return live
		end
		-- The index is read only when it is built: until then the kept copy or the live tree stands in (never a build here).
		local index = BI.Peek()
		local key = tostring(Agio.Config.GetCategoryCopy()) .. "|" .. tostring(index) .. "|" .. tostring(index and index.named)
		if key ~= browseTreeKey then
			browseTreeKey = key
			local locale, build = BI.ClientTag()
			browseTree = BI.PickCategoryTree(live, locale, build, function()
				return index and BI.BuildCategories(index) or {}
			end)
		end
		return browseTree
	end
	N.CategoryTree = CategoryTree

	local function FlattenCategories()
		local cats = CategoryTree()
		local rows = {}
		for i = 1, #cats do
			local c = cats[i]
			local hasSubs = type(c.subCategories) == "table" and #c.subCategories > 0
			-- A class the player has not toggled keeps its default (Objetos de comercio open); a toggle is remembered.
			local expanded = expandedCats[c.id]
			if expanded == nil then
				expanded = OpenByDefault(c)
			end
			rows[#rows + 1] = {
				id = c.id,
				name = c.name,
				filters = c.filters,
				implicitFilter = c.implicitFilter,
				isSub = false,
				hasSubs = hasSubs,
				expanded = expanded,
			}
			if hasSubs and expanded then
				for j = 1, #c.subCategories do
					local s = c.subCategories[j]
					rows[#rows + 1] = {
						id = s.id,
						name = s.name,
						filters = s.filters,
						implicitFilter = s.implicitFilter,
						isSub = true,
						hasSubs = false,
						expanded = false,
					}
				end
			end
		end
		return rows
	end

	RenderNav = function(skipLayout)
		-- In browse mode the Categorías tab follows the index: a name that arrives later can make the first category.
		local offered = not browseMode or #CategoryTree() > 0
		local changed = offered ~= categoriesOffered
		categoriesOffered = offered
		if not skipLayout or changed then
			N.LayoutModeButtons()
		end
		N.SetModeSelected(navMode)
		if not skipLayout and not N.isLayouting then
			N.LayoutLeftPanels()
		end

		for i = 1, #navButtons do
			navButtons[i]:Hide()
		end
		if navMode == "topsellers" then
			N.navScrollInd:Update(0, 0, 0)
			return
		end

		local entries = {}
		do
			-- One count pass for the whole tree (nil while it runs: the rows show no count yet). It counts the items Agio knows, so it
			-- shows in browse mode only: with the house open the list holds what is for sale.
			local counts = browseMode and CountsOf(CategoryTree(), "browse") or nil
			local flat = FlattenCategories()
			for i = 1, #flat do
				local node = flat[i]
				-- A parent with subcategories carries the prototype's "+" or "−" text; subcategories are indented under it.
				local expander = nil
				if node.hasSubs and not node.isSub then
					expander = node.expanded and "\226\136\146" or "+"
				end
				entries[#entries + 1] = {
					kind = "cat",
					id = node.id,
					node = node,
					label = node.name,
					expander = expander,
					count = counts and counts[NodeKey(node)] or nil,
					indent = node.isSub and 23 or 5,
					-- A text search runs across all categories, so no category stays highlighted meanwhile.
					active = (selectedCatId == node.id) and GetSearchText() == "",
				}
			end
		end

		N.visibleNavRows = N.CalcBoxRows(N.navBox, NAV_ROW_H, N.visibleNavRows * NAV_ROW_H + 2)
		local maxOff = math.max(0, #entries - N.visibleNavRows)
		if catScrollOffset > maxOff then catScrollOffset = maxOff end
		if catScrollOffset < 0 then catScrollOffset = 0 end

		local hasScroll = N.navScrollInd:Update(#entries, N.visibleNavRows, catScrollOffset)
		local rightPad = hasScroll and -Agio.UI.BuyNavPanel.SCROLL_W or 0

		-- One row more than the ones that fit whole: the box cuts it, as the prototype's scrolled list does.
		for slot = 1, N.visibleNavRows + 1 do
			local e = entries[slot + catScrollOffset]
			if not e then break end
			local btn = navButtons[slot]
			if not btn then
				btn = CreateFrame("Button", nil, N.navBox)
				---@cast btn AHBuyNavButton
				btn:SetHeight(NAV_ROW_H)
				Agio.UI.OfferGrid.BindListRow(btn, true)
				-- The prototype's .ah-tr: the glyph (12 px), the label, and the count at the right edge.
				btn._expander = Theme.CreateText(btn, "muted")
				btn._expander:SetJustifyH("CENTER")
				btn._expander:SetWidth(12)
				btn._lbl = Theme.CreateText(btn, "text", 11) -- the prototype's tree labels, 12 px
				btn._lbl:SetJustifyH("LEFT")
				btn._lbl:SetWordWrap(false)
				btn._count = Theme.CreateText(btn, "small", "muted") -- the tree's item count
				btn._count:SetJustifyH("RIGHT")
				btn._count:SetWordWrap(false)
				navButtons[slot] = btn
			end
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", N.navBox, "TOPLEFT", 0, NAV_ROW_RISE - (slot - 1) * NAV_ROW_H)
			btn:SetPoint("TOPRIGHT", N.navBox, "TOPRIGHT", rightPad, NAV_ROW_RISE - (slot - 1) * NAV_ROW_H)

			-- The row as a list row: its stripe, its hover, and the selected row's tint and bar (prototype .ah-tr.on).
			btn._navActive = e.active == true
			Agio.UI.OfferGrid.PaintListRow(btn, (slot + catScrollOffset) % 2 == 0, btn._navActive)
			Theme.Text.Apply(btn._lbl, e.active and "text" or "dim")
			btn._count:ClearAllPoints()
			btn._count:SetPoint("RIGHT", btn, "RIGHT", -5, 0)
			btn._count:SetText(e.count ~= nil and tostring(e.count) or "")
			btn._expander:ClearAllPoints()
			btn._expander:SetPoint("LEFT", btn, "LEFT", e.indent or 5, 0)
			btn._expander:SetText(e.expander or "")
			btn._lbl:ClearAllPoints()
			btn._lbl:SetPoint("LEFT", btn, "LEFT", (e.indent or 5) + 18, 0)
			btn._lbl:SetPoint("RIGHT", btn._count, "LEFT", -6, 0)
			btn._lbl:SetText(e.label)

			btn:SetScript("OnClick", function()
				do
					if N.tourProbe and N.tourProbe.active then
						N.CancelTourProbe("player_action")
					end
					local node = e.node
					if node.hasSubs and not node.isSub then
						-- The toggle flips what is drawn (a default-open class too), and the choice is kept for the session.
						expandedCats[node.id] = not node.expanded
					end
					if N.IsCategoryListed(node.id) then
						RenderNav()
						return
					end
					-- Picking a category ends the text search, so the category result is what shows.
					if GetSearchText() ~= "" then
						N.searchBox:SetText("")
					end
					selectedCatId = node.id
					selectedCatFilters = node.filters
					selectedCatImplicitFilter = node.implicitFilter
					SaveBuyCategoryId(selectedCatId)
					RenderNav()
					TriggerLiveSearch()
				end
			end)
			btn:Show()
		end
	end

	N.left:SetScript("OnSizeChanged", function()
		if N.isLayouting or N.isDraggingSplit then return end
		N.LayoutLeftPanels()
		if RenderNav then
			Theme.Window.Resized(N.navBox, "buy.nav", function()
				if not (N.isLayouting or N.isDraggingSplit) and RenderNav then
					RenderNav(true)
				end
			end)
		end
		if RenderItems then
			Theme.Window.Resized(N.itemsBox, "buy.items", function()
				if not (N.isLayouting or N.isDraggingSplit) and RenderItems then
					RenderItems()
				end
			end)
		end
	end)

	N.navBox:SetScript("OnSizeChanged", function()
		if N.isLayouting or N.isDraggingSplit then return end
		Theme.Window.Resized(N.navBox, "buy.nav", function()
			if not (N.isLayouting or N.isDraggingSplit) and RenderNav then
				RenderNav(true)
			end
		end)
	end)

	N.itemsBox:SetScript("OnSizeChanged", function()
		if N.isLayouting or N.isDraggingSplit then return end
		Theme.Window.Resized(N.itemsBox, "buy.items", function()
			if not (N.isLayouting or N.isDraggingSplit) and RenderItems then
				RenderItems()
			end
		end)
	end)

	N.navBox:SetScript("OnMouseWheel", function(_, delta)
		catScrollOffset = math.max(0, catScrollOffset - delta)
		RenderNav()
	end)

	N.itemsBox:SetScript("OnMouseWheel", function(_, delta)
		itemScrollOffset = math.max(0, itemScrollOffset - delta)
		RenderItems()
	end)

	-- Switching between the list tabs drops everything the previous mode listed, so its items
	-- (and any query still queued for it) never stay on screen under the new mode.
	local function ResetBrowseList()
		if refresh then refresh.Stop("mode_changed") end
		CancelParkedBrowse("mode_changed")
		N.CancelKnownBrowse("mode_changed")
		listQueue = {}
		listQueueIdx = 0
		listAccum = {}
		browseAwaiting = false
		N.browseLazy = nil
		browseItems = {}
		itemScrollOffset = 0
		HideLoading()
		SelectItem(nil)
	end

	-- The price refresh of the list on screen: the icon next to the search box runs it, a second click stops it (PriceRefresh).
	-- The rows it covers: the first 50 rows of the list as it is sorted.
	local function RefreshEntries()
		if navMode == "topsellers" and topHidden then
			return {}
		end
		if N.browseLazy then
			N.MaterializeLazyRows(itemOrder == N.browseLazy.order and math.min(#N.browseLazy.hits, PriceRefresh.CAP) or #N.browseLazy.hits)
		end
		return PriceRefresh.Entries(DisplayedItems(), PriceRefresh.CAP)
	end

	-- Why the refresh may not go on now: a Full Scan or the Sniper owns the auction queries. nil when it may.
	local function RefreshBlockReason()
		-- Browse mode has no auction house open: a price refresh would query it, so it never starts.
		if browseMode then
			return "browse"
		end
		local scanner = Agio.AuctionScanner
		local status = scanner and scanner.GetFullScanStatus and scanner.GetFullScanStatus() or nil
		if status and status.state ~= "idle" then
			return "fullscan"
		end
		local sniper = Agio.MODULES.SniperEngine
		if sniper and sniper.IsActive and sniper.IsActive() then
			return "sniper"
		end
		if Agio.MODULES.PriceRefresh.IsRunning("quick") then
			return "quick_list"
		end
		if Agio.MODULES.PriceRefresh.IsRunning("deals") then
			return "deals"
		end
		if Agio.MODULES.PriceRefresh.IsRunning("sell") then
			return "sell_tab"
		end
		return nil
	end

	-- The answer of a refreshed item: its minimum buyout of the batch is its price in every open window (Agio.PriceFeed). The
	-- price history keeps it too (GetBrowseItems records every browse row), and the rows are drawn once the batch is in
	-- (onProgress). PriceRefresh passes only the items the answer prices; the feed ignores an item without a price.
	local function ApplyRefreshPrice(entry, copper)
		Agio.PriceFeed.Publish({ [entry.key] = copper }, "refresh")
	end

	-- The check of a search that gets no answer (OfferCheck): N.offerCheck, created here (the N table keeps the locals of this
	-- function under the Lua 5.1 limit of 200).
	N.sameSelected = function(itemKey)
		return selectedItem ~= nil and selectedItem.itemKey ~= nil and Agio.AH.Query.SameItemKey(selectedItem.itemKey, itemKey)
	end
	N.offerCheck = Agio.MODULES.OfferCheck.New({
		now = function() return _G.GetTime and _G.GetTime() or 0 end,
		after = function(sec, fn)
			if _G.C_Timer and type(_G.C_Timer.After) == "function" then
				_G.C_Timer.After(sec, fn)
			end
		end,
		keyOf = function(itemKey) return Agio.AH.Api.KeyString(itemKey) end,
		send = function(itemKey) return Agio.AH.Query.SearchItemKeys({ itemKey }) end,
		browse = function() return Agio.AH.Query.BrowseLedger() end,
		active = function() return root:IsShown() and Agio.AH.Gate.IsAHOpen() and not browseMode end,
		onWaiting = function(itemKey)
			-- Offers already on screen stay with their "Updating..." mark.
			local item = selectedItem
			if not item or not N.sameSelected(itemKey) or (item.offers and #item.offers > 0) then return end
			HideLoading()
			N.setOfferNote(Text("offer_waiting"))
		end,
		onNobody = function(itemKey)
			local item = selectedItem
			if not item or not N.sameSelected(itemKey) then return end
			-- The answer without the item is recorded as an empty search answer: the item has no offers in the open house.
			item.offers = {}
			Agio.AH.Query.RememberOffers(itemKey, {}, item.isCommodity)
			Agio.AH.Query.RecordSearchAbsent(itemKey)
			HideLoading()
			RenderItems()
			RenderOffers()
			N.setOfferNote(Text("offer_nobody"))
		end,
		onFound = function(itemKey)
			if not N.sameSelected(itemKey) then return end
			-- The house names the item: it is searched once more, for the last time (OfferCheck ends the wait if it stays silent).
			RunSearchTimed("select", itemKey, nil, true)
		end,
		onSilent = function(itemKey)
			if not N.sameSelected(itemKey) then return end
			HideLoading()
			N.setOfferNote(Text("offer_silent"))
		end,
	})

	refresh = PriceRefresh.New({
		owner = "buy",
		now = function() return _G.GetTime and _G.GetTime() or 0 end,
		after = function(sec, fn)
			if _G.C_Timer and type(_G.C_Timer.After) == "function" then
				_G.C_Timer.After(sec, fn)
			end
		end,
		send = function(itemKeys) return Agio.AH.Query.SearchItemKeys(itemKeys) end,
		apply = ApplyRefreshPrice,
		guard = RefreshBlockReason,
		waiting = function() return Agio.AH.Gate.HasWaitingUser() end,
		onProgress = function()
			if refresh and refresh.IsRunning() then
				EmitRefreshProgress()
			end
			if root:IsShown() then
				RenderItems()
			end
		end,
		onStop = function(reason)
			N.SetRefreshBusy(false)
			if navMode == "topsellers" then
				RebuildTopSellerRows()
			end
			-- The run is over (IsRunning is false now): the bar goes back to whatever else is loading, else it is cleared.
			HideLoading()
			if root:IsShown() then
				RenderItems()
			end
		end,
	})

	N.refreshBtn:SetScript("OnClick", function()
		if refresh.IsRunning() then
			refresh.Stop("second_click")
			return
		end
		N.SetRefreshBusy(true)
		local ok, reason = refresh.Start(RefreshEntries(), navMode)
		if ok then
			return
		end
		N.SetRefreshBusy(false)
		if reason == "fullscan" then
			Agio.Kit.Notify(Text("refresh_refused_fullscan"), "warn")
		elseif reason == "sniper" then
			Agio.Kit.Notify(Text("refresh_refused_sniper"), "warn")
		elseif reason == "deals" then
			Agio.Kit.Notify(Text("refresh_refused_deals"), "warn")
		elseif reason == "sell_tab" then
			Agio.Kit.Notify(Text("refresh_refused_sell"), "warn")
		elseif reason == "browse" then
			Agio.Kit.Notify(Text("refresh_refused_browse"), "warn")
		elseif reason == "empty" then
			Agio.Kit.Notify(Text("refresh_empty"), "info")
		end
	end)

	if Agio.Events and Agio.Events.On then
		-- The client became ready: a step the throttle held goes on.
		Agio.Events.On("AH_THROTTLE_READY", function()
			refresh.Pump()
		end)
		-- A Full Scan that starts ends the refresh.
		Agio.Events.On("FULL_SCAN_STATE", function(status)
			if refresh.IsRunning() and type(status) == "table" and status.state ~= "idle" then
				refresh.Stop("fullscan_started")
			end
		end)
		-- The index changed (a join: a scan or a price answer added items; or the names came). The header and the categories are
		-- drawn again in the normal Buy view too (both count from the index); a browse list on screen is read again as well.
		-- The normal list is not searched again: its rows come from the auction house's own answer.
		Agio.Events.On("BROWSE_INDEX_CHANGED", function()
			if root:IsShown() then
				Agio.SafeCall("ah", "buy.index", function()
					page.Layout()
					RenderNav(true)
					if browseMode then
						TriggerLiveSearch()
					end
				end)
			end
			if N.tourProbe and N.tourProbe.active and N.tourProbe.state == "waiting_index" then
				Agio.SafeCall("tour", "probe.indexReady", function()
					if N.tourProbeOnIndexReady then
						N.tourProbeOnIndexReady()
					end
				end)
			end
		end)
		-- The category counts are ready (one pass over the index, sliced): the header and category rows are drawn again.
		Agio.Events.On("BROWSE_COUNTS_CHANGED", function()
			if root:IsShown() then
				Agio.SafeCall("ah", "browse.counts", function()
					if browseMode then
						page.Layout()
					end
					RenderNav(true)
				end)
			end
		end)
		-- A language change: the rows on screen were built with the names of the old language, so their names are read again
		-- (the item data of the rows is the same; only the name text changes). Nothing is searched again.
		Agio.Events.On(LANGUAGE_CHANGED, function()
			Agio.SafeCall("ah", "browse.language", function()
				for i = 1, #browseItems do
					local item = browseItems[i]
					local name = item and item.id and Agio.ItemInfo.Name(item.id) or nil
					if name then
						item.name = name
					end
				end
				local name = selectedItem and selectedItem.id and Agio.ItemInfo.Name(selectedItem.id) or nil
				if name then
					selectedItem.name = name
				end
				RenderItems()
				RenderOffers()
				if sideChart then
					sideChart:SetItem(selectedItem)
				end
			end)
		end)
	end
	-- The Sniper that starts ends the refresh (its own queries own the auction house).
	local sniperModule = Agio.MODULES.SniperEngine
	if sniperModule and sniperModule.OnUpdate then
		sniperModule.OnUpdate(function()
			if refresh.IsRunning() and sniperModule.IsActive and sniperModule.IsActive() then
				refresh.Stop("sniper_started")
			end
		end)
	end

	-- Mode switch handlers: Categorías and Más vendidos on one line; only a click saves the chosen tab (D16), so a
	-- fallback (neutral house, browse mode) never overwrites the saved choice.
	local function ShowCategories(save)
		if navMode ~= "categories" then
			ResetBrowseList()
		end
		navMode = "categories"
		if save ~= false then
			lastTab = "categories"
			SaveBuyTab("categories")
		end
		catScrollOffset = 0
		RenderNav()
		if browseMode or selectedCatId ~= nil then
			TriggerLiveSearch()
		end
	end

	-- "Más vendidos": the ranking, read locally, with the hidden-items controls of the item list's header line.
	local function ShowTopSellers(save)
		if navMode ~= "topsellers" then
			ResetBrowseList()
		end
		navMode = "topsellers"
		if save ~= false then
			lastTab = "topsellers"
			SaveBuyTab("topsellers")
		end
		topHidden = false
		catScrollOffset = 0
		RenderNav()
		TriggerLiveSearch()
	end

	-- The mode switch (BuyNavPanel) picks a tab through SelectMode; only the click saves it (D16).
	SelectMode = function(key)
		if key == "topsellers" then
			ShowTopSellers(true)
		else
			ShowCategories(true)
		end
	end

	favToggleBtn:SetScript("OnClick", function()
		if not selectedItem then return end
		ToggleItemFavorite(selectedItem)
		RenderItems()
		RenderOffers()
	end)

	AhToast = function(message, kind)
		-- Non-intrusive toast: the Auction House view is never covered by routine warnings. The
		-- compact modal is reserved for the price-change warning and the explicit confirmations.
		Agio.Kit.Notify(message, kind or "info")
	end

	-- Browse mode, typing: the name search runs when the typing pauses (0.3 s), so a key press does not start a pass.
	function N.ScheduleBrowseSearch()
		N.CancelBrowseDebounce()
		local gen = N.browseDebounce
		local timer = _G.C_Timer
		if timer and type(timer.After) == "function" then
			timer.After(0.3, function()
				if N.browseDebounce == gen then
					TriggerLiveSearch()
				end
			end)
		else
			TriggerLiveSearch()
		end
	end

	-- Typing: the placeholder follows the text and the category highlight follows whether a text search
	-- is active. Enter runs the search (TriggerLiveSearch applies the mode's scope). Clearing the text
	-- restores the mode's list.
	local searchWasEmpty = true
	-- HookScript: the template's own OnTextChanged shows the placeholder and the clear button, and stays.
	N.searchBox:HookScript("OnTextChanged", function(self, isUser)
		if not isUser then return end
		local q = GetSearchText()
		local nowEmpty = (q == "")
		if nowEmpty ~= searchWasEmpty then
			searchWasEmpty = nowEmpty
			RenderNav(true)
		end
		if browseMode then
			-- Browse mode: the names are searched once the typing stops; an emptied box lists the tab at once.
			if nowEmpty then
				TriggerLiveSearch()
			else
				N.ScheduleBrowseSearch()
			end
			return
		end
		if navMode == "topsellers" then
			RebuildTopSellerRows()
			itemScrollOffset = 0
			RenderItems()
		elseif nowEmpty then
			TriggerLiveSearch()
		end
	end)
	-- Enter or a click on the magnifier runs the search.
	Theme.Fields.OnSearchSubmit(N.searchBox, function(self)
		self:ClearFocus()
		TriggerLiveSearch()
	end)

	-- Live C_AuctionHouse event handlers
	if Agio.Events and Agio.Events.RegisterWoWEvent then
		local function HandleBrowseResults()
			-- The answer of a check (OfferCheck) of a silent search is its own: it never fills Categories nor the price refresh.
			local fresh = nil
			if N.offerCheck and N.offerCheck.IsChecking() then
				fresh = Agio.AH.Query.GetBrowseItems()
				if N.offerCheck.Answer(fresh, Agio.AH.Api.HasFullBrowseResults() == true) then return end
			end
			-- The list of a category or a text search takes its answer a page at a time (KnownBrowse). A price refresh's answer keeps
			-- its own path.
			if N.known.job and navMode == "categories" and not N.PriceRefreshRunning() then
				N.TakePage()
				return
			end
			-- The items are read before the visibility check: a price refresh of another owner sends its searches while the
			-- Buy tab is hidden, and GetBrowseItems keeps their readings in HouseLatest.
			fresh = fresh or Agio.AH.Query.GetBrowseItems()
			-- The answer of a price refresh batch is its own: it prices the batch and never becomes the Categories list.
			-- PriceRefresh.Dispatch asks every running run (the Buy list and the quick list), once per frame.
			local now = _G.GetTime and _G.GetTime() or nil
			local taken = false
			if Agio.MODULES.PriceRefresh and Agio.MODULES.PriceRefresh.Dispatch then
				taken = Agio.MODULES.PriceRefresh.Dispatch(fresh, now)
			else
				taken = refresh.Answer(fresh)
			end
			if not root:IsShown() then return end
			if taken then return end
			for i = 1, #fresh do
				MarkMarket(fresh[i])
			end
			if reagentSearch and reagentSearch.active then
				-- Reagents are already listed locally; merge live auction counts/prices only.
				local byKey = {}
				for i = 1, #listAccum do
					byKey[listAccum[i].key] = listAccum[i]
				end
				for i = 1, #fresh do
					local it = fresh[i]
					local localItem = byKey[it.key]
					if localItem then
						localItem.minPrice = it.minPrice
						localItem.totalQuantity = it.totalQuantity
						localItem.offers = it.offers
						localItem.units = it.units
					end
				end
				N.browseLazy = nil
				browseItems = listAccum
				RenderItems()
				return
			end
			HideLoading()
			-- Any other browse event (the client's own latest results) leaves the rows as they are.
		end

		-- True when a search answer names the selected item (a commodity answer its item id, an item answer its key), or when the
		-- event carries no item (taken as the selected item's answer, as before).
		local function AnswerIsSelected(payload)
			if payload == nil then return true end
			if not selectedItem or not selectedItem.itemKey then return false end
			if type(payload) == "table" then
				return Agio.AH.Query.SameItemKey(selectedItem.itemKey, payload)
			end
			return Agio.ItemKey.ToID(selectedItem.itemKey) == tonumber(payload)
		end

		local function HandleSearchResults(payload)
			if not root:IsShown() then
				return
			end
			-- A reagent search owns the search results until its queue drains: every result is
			-- consumed by HandleReagentResults, never mistaken for the selected item's offers.
			if reagentSearch and reagentSearch.active then
				if HandleReagentResults() then
					return
				end
				HideLoading()
				return
			end
			if not selectedItem or not selectedItem.itemKey then
				HideLoading()
				return
			end
			HideLoading()
			if N.offerCheck then N.offerCheck.SearchAnswered(selectedItem.itemKey) end
			local timing = SearchTiming.ResultsArrived(selectedItem.itemKey)
			-- A new answer is the list as the server holds it now: the pieces bought since the last one are no longer pending.
			blocks.singleBatch.bought = {}
			local offers, isComm = Agio.AH.Query.GetSearchOffers(selectedItem.itemKey, selectedItem.isCommodity)
			-- The client may still hold an auction this batch bought whole: it is never listed again.
			if next(blocks.singleBatch.gone) then
				offers = Agio.MODULES.BuyLot.WithoutBought(offers, blocks.singleBatch.gone)
			end
			blocks.ShowItemOffers(offers, isComm)
			if N.tourProbe and N.tourProbe.active and #offers > 0 then
				N.tourProbe.state = "ready"
				N.tourProbe.active = false
				if N.tourProbe.onUpdate then
					Agio.SafeCall("tour", "probe.offersReady", N.tourProbe.onUpdate, "ready")
				end
			end
			if N.tourOffersCb then
				local cb = N.tourOffersCb
				N.tourOffersCb = nil
				Agio.SafeCall("tour", "offersReady", cb, #offers)
			end
			-- An answer with no offer says so in the grid at once; an answer with offers clears the note.
			N.setOfferNote(#offers == 0 and Text("offer_nobody") or nil)
			SearchTiming.Drawn(timing, { offers = #offers, commodity = isComm == true })
			-- The price is stored by the query's central recorder, from the event. An empty answer is an absence only when the
			-- event names the selected item.
			if #offers == 0 and AnswerIsSelected(payload) then
				Agio.AH.Query.RecordSearchAbsent(selectedItem.itemKey)
			end
			if sideChart and sideChart.Refresh then
				sideChart:Refresh()
			end
			-- The open item's results are current again.
			Agio.AH.Buy.ClearListStale("results", "buy")
		end

		-- A search answer of another item (a purchase of the quick buy list) is not this view's, except for the reagent search,
		-- which keeps every answer of its queue.
		local function ForSelectedItem(handler)
			return function(_, payload)
				-- The Sniper searches in the background: its answer is never this view's, even when it names the same item.
				local owner = Agio.AH.Query.SearchOwner and Agio.AH.Query.SearchOwner(payload) or nil
				if owner == "sniper" then
					return
				end
				local id = type(payload) == "table" and tonumber(payload.itemID) or tonumber(payload)
				if id and selectedItem and not (reagentSearch and reagentSearch.active) and tonumber(selectedItem.id) ~= id then
					return
				end
				handler(payload)
			end
		end
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", HandleBrowseResults)
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", HandleBrowseResults)
		Agio.Events.RegisterWoWEvent("COMMODITY_SEARCH_RESULTS_UPDATED", ForSelectedItem(HandleSearchResults))
		Agio.Events.RegisterWoWEvent("ITEM_SEARCH_RESULTS_UPDATED", ForSelectedItem(HandleSearchResults))
		-- Later pages of the results (the more expensive offers) update the grid in place; no query is sent for them.
		Agio.Events.RegisterWoWEvent("COMMODITY_SEARCH_RESULTS_ADDED", ForSelectedItem(HandleSearchResults))
		Agio.Events.RegisterWoWEvent("ITEM_SEARCH_RESULTS_ADDED", ForSelectedItem(HandleSearchResults))
		-- Closing the Auction House ends the session: no stale quantity or green batch is kept.
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
			if N.offerCheck then N.offerCheck.Cancel("ah_closed") end
			lotBatch = nil
			leftHighlight = nil
			if flipQtyInput then
				flipQtyInput:SetValue(0)
			end
		end)
	end

	if Agio.Events and Agio.Events.On then
		-- The Auction House closed: a parked query is dropped and never sent when it opens again.
		Agio.Events.On("AH_CLOSED", function()
			refresh.Stop("ah_closed")
			if N.known.job then
				-- The rows were what the house had for sale: the next opening asks again.
				N.CancelKnownBrowse("ah_closed")
				browseItems = {}
				itemScrollOffset = 0
			end
			CancelParkedBrowse(Agio.Enums.PurchaseRefusal.AH_CLOSED)
			purchaseReload.Cancel()
			SearchTiming.CancelOpen(Agio.Enums.PurchaseRefusal.AH_CLOSED)
			-- Closing the window drops the browse text (#158): the next opening starts with an empty box.
			N.CancelBrowseSearch()
			N.searchBox:SetText("")
		end)
		-- What was bought comes off what the materials search asked for, so selecting the item again offers only the rest.
		Agio.Events.On(Agio.Contracts.EVENTS.AH_BUY_COMPLETED, function(buy)
			local id = type(buy) == "table" and Agio.ItemKey.ToID(buy.itemKey or buy.itemID) or nil
			for i = 1, id and #browseItems or 0 do
				local item = browseItems[i]
				if item.wantedQty and tonumber(item.id) == id then
					item.wantedQty = math.max(0, item.wantedQty - (tonumber(buy.qty) or 0))
				end
			end
		end)
		Agio.Events.On("AH_PURCHASE_SUCCEEDED", function(purchase)
			if type(purchase) ~= "table" or not selectedItem then
				return
			end
			local kept = blocks.singleBatch.kept
			blocks.singleBatch.kept = nil
			if kept ~= nil and kept == purchase.itemID then
				return
			end
			if Agio.ItemKey.ToID(selectedItem.itemKey) == purchase.itemID then
				purchaseReload.Request(purchase.itemID)
			end
		end)
		Agio.Events.On("FULL_SCAN_FINISHED", function(payload)
			if type(payload) == "table" and payload.outcome == "done" then
				root:RefreshListsAfterFullScan()
			end
		end)
		Agio.Events.On("AH_HOUSE_CHANGED", function()
			root:RefreshPricesAfterHouseChange()
		end)
		Agio.Events.On("OFFER_COLUMNS_CHANGED", function()
			if root:IsShown() and RenderOffers then
				RenderOffers()
			end
		end)
		-- Every emitter writes the split it wants first (a reset writes the default, Cancel the restored value): read it back.
		Agio.Events.On("AH_LAYOUT_RESET", function()
			local oc = Agio.MODULES and Agio.MODULES.OfferColumns
			local saved = oc and oc.GetBuySplitRatio and oc.GetBuySplitRatio() or nil
			N.navSplitRatio = saved or 0.40
			N.LayoutLeftPanels()
			if root:IsShown() then
				if RenderNav then RenderNav() end
				if RenderItems then RenderItems() end
			end
		end)
		Agio.Events.On("ITEM_INFO_UPDATED", function()
			if not root:IsShown() or not Agio.AH.Query.RefreshItemDisplay then return end
			local anyChanged = false
			local selChanged = false
			for i = 1, #browseItems do
				local it = browseItems[i]
				if it.pendingInfo then
					if Agio.AH.Query.RefreshItemDisplay(it) then
						anyChanged = true
						if selectedItem and selectedItem.key == it.key then
							selChanged = true
						end
					end
				end
			end
			if anyChanged then
				RenderItems()
				if selChanged then
					RenderOffers()
					if sideChart and selectedItem then
						sideChart:SetItem(selectedItem)
					end
				end
			end
		end)
	end

	-- Ask Mode and Quick differ only in how a purchase is confirmed (see BuyPolicy): the window never changes with them.
	RenderOffers()

	-- The unit of the quantity field changed (this selector, or another window): the selector follows the preference, the
	-- header is laid out again, and a lot batch (written in the old unit) is dropped with its number.
	local function OnQtyUnitChanged()
		if unitSelector then
			unitSelector:SetSelected(BV.SavedQtyUnit(), true)
		end
		if lotBatch then
			lotBatch = nil
			flipQtyInput:SetValue(0)
		end
		if StacksMode() and quickQtyBox and (quickQtyBox:GetValue() or 0) <= 0 then
			blocks.SyncQtyMax()
			quickQtyBox:SetValue(1)
		end
		LayoutCenterTop()
		RenderOffers()
	end

	if Agio.Events and Agio.Events.On then
		Agio.Events.On("CONFIG_CHANGED", function(key)
			if key == "ahQtyUnit" then
				OnQtyUnitChanged()
			end
		end)
		-- The buy lists window changed the Favorites list: the stars of the list follow it at once.
		Agio.Events.On("AH_LISTS_CHANGED", function()
			if root:IsShown() then
				RenderItems()
				RenderOffers()
			end
		end)
	end
	-- The stack size of an item arrives with its client data: the pills (ShowQuantity) and the "× N" of the header follow it as
	-- soon as it is known, in every unit (a stackable item shows its pills once its size is known, a non-stackable one never does).
	-- The client answers for every item it loads: only the selected one moves the header.
	function blocks.OnItemInfo(itemID)
		if selectedItem and tonumber(itemID) == tonumber(selectedItem.id) then
			LayoutCenterTop()
		end
	end
	if Agio.Events and Agio.Events.RegisterWoWEvent then
		Agio.Events.RegisterWoWEvent("GET_ITEM_INFO_RECEIVED", function(_, itemID) blocks.OnItemInfo(itemID) end)
	end
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("ITEM_INFO_LOADED", function(itemID) blocks.OnItemInfo(itemID) end)
	end

	-- The column layout. Normal mode: the left list, the offers column (center) and the side panel. Browse mode (Ver subasta)
	-- has no offers column: the left list keeps its narrow width and the price panel (AHFrame) takes the rest of the window.
	-- The widths come from the window (SetColumnWidths, SetSideWidth).
	local leftWidth, sideWidth = 262, 280
	local layoutState = { centerShown = true, starInList = false }
	local columnGap = Theme.Num("gap") or 14
	local function LayoutColumns()
		local headH = Theme.Heading.Metrics().height
		columnGap = Theme.Num("gap") or 14
		page.frame:SetHeight(headH)
		center:SetShown(not browseMode)
		-- The page header spans the columns (to the side panel, or to the left column while browsing); the left column and the
		-- centre start below it.
		page.frame:ClearAllPoints()
		page.frame:SetPoint("TOPLEFT", root, "TOPLEFT", 0, 0)
		if browseMode then
			page.frame:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", 0, 0)
		else
			page.frame:SetPoint("TOPRIGHT", root, "TOPRIGHT", -sideWidth, 0)
		end
		page.Layout()
		N.left:ClearAllPoints()
		N.left:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -headH)
		N.left:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", 0, 0)
		N.left:SetWidth(leftWidth)
		layoutState.centerShown = not browseMode
		N.LayoutModeButtons()
		center:ClearAllPoints()
		center:SetPoint("TOPLEFT", N.left, "TOPRIGHT", columnGap, 0)
		center:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -sideWidth, 0)
		blocks.LayoutHint()
		LayoutOfferColumns()
	end

	-- The favourite star: on the offers title in the normal mode, and at the left of the search row in browse mode.
	local function PlaceFavoriteStar()
		favToggleBtn:ClearAllPoints()
		if browseMode then
			-- Browse mode has no mid header to hold the star (prototype: the browse list has no star), so it is hidden.
			favToggleBtn:Hide()
		else
			favToggleBtn:SetParent(centerTop)
			favToggleBtn:SetPoint("RIGHT", 0, 0)
			favToggleBtn:Show()
		end
		layoutState.starInList = browseMode
	end

	function root:SetColumnWidths(leftW, sideW)
		leftWidth = leftW
		sideWidth = sideW
		LayoutColumns()
	end

	function root:SetSideWidth(sideW)
		root:SetColumnWidths(leftWidth, sideW)
	end

	-- The R key and the refresh button. R searches only the selected item's offers, at once: the search is the player's
	-- request, sent now or parked in the one slot until the client is ready (a newer R replaces the parked one, so repeated
	-- presses never duplicate it). With no item selected R does nothing, in every list Favoritos included.
	function root:QuickRefresh()
		-- Browse mode has no auction house open: the R key never queries it.
		if browseMode then
			return
		end
		local item = selectedItem
		if not (item and item.itemKey) then
			return
		end
		leftHighlight = nil
		RunSearchTimed("r", item.itemKey)
	end

	-- A Full Scan finished with prices stored (FULL_SCAN_FINISHED "done"): every Buy list re-renders at once from the latest
	-- prices. Top sellers and Favoritos build their rows from Agio.PriceEngine (the reference and the % Mkt figure), so their
	-- rows are rebuilt; the other lists are drawn again with the current prices of their rows. No list is queried again:
	-- the selected item's offers are searched once, as the player's request, so the offers grid is current too.
	-- The lists' prices are read again in the open house (Agio.AH.GetOpenHouseKey): the session live readings are dropped, and
	-- each row shows the stored latest price of its item and its market value. A row with no stored price keeps the price it has.
	local function RestampPrices()
		Agio.PriceFeed.ClearLive("buy.restamp")
		for i = 1, #browseItems do
			local stored = StoredMinPrice(browseItems[i])
			if stored then
				browseItems[i].minPrice = stored
			end
			MarkMarket(browseItems[i])
		end
		if selectedItem then
			local stored = StoredMinPrice(selectedItem)
			if stored then
				selectedItem.minPrice = stored
			end
			MarkMarket(selectedItem)
		end
		if navMode == "topsellers" then
			RebuildTopSellerRows()
		end
	end

	-- The open house changed (AH_HOUSE_CHANGED): re-evaluate Top sellers for the new house and take its prices. No search is sent.
	function root:RefreshPricesAfterHouseChange()
		if N.RefreshTopSellersOffered then
			N.RefreshTopSellersOffered()
		end
		RestampPrices()
		RenderItems()
		RenderOffers()
		if sideChart and selectedItem then
			sideChart:SetItem(selectedItem)
		end
	end

	function root:RefreshListsAfterFullScan()
		local t0 = _G.GetTime and _G.GetTime() or 0
		RestampPrices()
		RenderItems()
		RenderOffers()
		if sideChart and selectedItem then
			sideChart:SetItem(selectedItem)
		end
		local searched = false
		if root:IsShown() and Agio.AH.Gate.IsAHOpen() and selectedItem and selectedItem.itemKey then
			searched = true
			RunSearchTimed("fullscan_reload", selectedItem.itemKey)
		end
		Agio.Log("info", "ah.buy", "fullscan.lists.refreshed", "Buy lists re-rendered with the prices of the Full Scan", {
			mode = navMode,
			rows = S.BrowseCount(),
			offers = selectedItem and selectedItem.offers and #selectedItem.offers or 0,
			searched = searched,
			duration = (_G.GetTime and _G.GetTime() or t0) - t0,
		})
	end

	-- Called by AHFrame when the player leaves the tab (tab_changed) or the frame is closed.
	function root:CancelParkedQuery(reason)
		-- The price refresh and the materials sequence belong to the tab they started in: a tab change ends them.
		refresh.Stop(reason)
		if N.offerCheck then N.offerCheck.Cancel(reason) end
		StopReagentSequence()
		N.ParkPages(reason)
		-- A purchase the player made stays held when the tab changes; the Auction House closing drops it.
		local dropped = CancelParkedBrowse(reason, reason ~= Refusal.AH_CLOSED and { buy = true } or nil)
		-- A search already sent that is still waiting for its results ends here too: those results are not drawn.
		SearchTiming.CancelOpen(reason)
		return dropped
	end

	function root:Refresh()
		RenderNav()
		if navMode == "topsellers" then
			RebuildTopSellerRows()
		elseif navMode ~= "search" and #browseItems == 0 then
			local BI = Agio.MODULES and Agio.MODULES.BrowseIndex
			local timer = _G.C_Timer
			if timer and type(timer.After) == "function" and BI and not BI.IsBuilt() then
				timer.After(0, function()
					if root:IsShown() and navMode ~= "topsellers" and navMode ~= "search" and #browseItems == 0 then
						TriggerLiveSearch()
					end
				end)
			else
				TriggerLiveSearch()
			end
		end
		RenderItems()
		RenderOffers()
		if sideChart then
			sideChart:SetItem(selectedItem)
		end
	end

	--- Browse mode on or off (the window's session flag, set by AHFrame before the window is drawn). In browse mode the
	--- controls that act on the auction house are hidden (the price refresh, the quantity field and its selector), the
	--- category button is hidden when the client has no categories, and the lists read the offline index (TriggerBrowseList).
	--- Each change drops the lists on screen: the window draws its own tab again afterwards.
	---@param on boolean
	function root:ApplyBrowseMode(on)
		local want = on == true
		if want == browseMode then
			return
		end
		ResetBrowseList()
		N.listedCatId = nil
		browseMode = want
		local node = FindCategoryNode(CategoryTree(), SavedBuyCategoryId())
		if node then
			selectedCatId = node.id
			selectedCatFilters = node.filters
			selectedCatImplicitFilter = node.implicitFilter
		else
			selectedCatId = nil
			selectedCatFilters = nil
			selectedCatImplicitFilter = nil
		end
		-- The text of one mode does not carry into the other: the box is emptied both ways, and a browse search ends with it.
		N.CancelBrowseSearch()
		N.searchBox:SetText("")
		N.SetBrowseLayout(want)
		local hasCategories = #CategoryTree() > 0
		if want and navMode == "categories" and not hasCategories and topSellersOffered then
			navMode = "topsellers"
			topHidden = false
		end
		-- The Categorías tab's visibility is decided by the mode bar's layout (N.LayoutModeButtons, through LayoutColumns below).
		categoriesOffered = not want or hasCategories
		offersRefreshBtn:SetShown(not want)
		LayoutColumns()
		PlaceFavoriteStar()
		LayoutCenterTop()
		RenderNav()
		if want then
			TriggerLiveSearch()
		end
		RenderItems()
		RenderOffers()
		if sideChart then
			sideChart:SetItem(selectedItem)
		end
	end

	-- Whether the window is in browse mode (the view's own state, see ApplyBrowseMode).
	---@return boolean
	function root:IsBrowseMode()
		return browseMode
	end

	function root:GetSelectedItem()
		return selectedItem
	end

	---@return number|nil
	function root:GetSelectedItemId()
		return ItemID(selectedItem)
	end

	-- Offline tests: selects an item without sending its search (a click on the row does that).
	function root:SelectItemForTests(item)
		SelectItem(item, true)
	end

	-- Offline tests: the quantity field (its maximum is the units on sale of the selected item, see blocks.SyncQtyMax).
	function root:QuantityBoxForTests()
		return quickQtyBox
	end

	-- Offline tests: the browse layout (the offers column, the search box, the star's place, the categories shown).
	function root:BrowseLayoutForTests()
		return {
			browse = browseMode,
			centerShown = layoutState.centerShown,
			leftWidth = leftWidth,
			searchShown = N.searchBox:IsShown() == true,
			refreshShown = N.refreshBtn:IsShown() == true,
			searchText = GetSearchText(),
			starInList = layoutState.starInList,
			categoriesShown = N.modeSeg:IsOptionShown("categories"),
			categories = #CategoryTree(),
		}
	end

	-- Offline tests (issue #158): the text search box of the left column, to type into it as a keystroke does.
	function root:SearchBoxForTests()
		return N.searchBox
	end

	-- Offline tests and the smoke run: the left column's mode switch (shown only with both tabs), the tab in use, and the top
	-- of the content under the mode tabs (the tree or the list starts there).
	function root:ModeSwitchForTests()
		return {
			shown = N.modeSeg.frame:IsShown() == true,
			mode = navMode,
			contentTop = N.contentTop,
			topOffered = topSellersOffered == true,
		}
	end

	--- Offline tests: the number the header shows as the catalogue count (nil when the text has none).
	---@return integer|nil
	function root:CatalogCountForTests()
		return tonumber(tostring(page.sub:GetText()):match("(%d+)"))
	end

	-- Offline tests and the smoke run: lays the header out at `width` px (the client sizes centerTop by its anchors) and
	-- reports the width the controls on the right take (`used`, the title's inset included), the room left for the title
	-- (`room`), the header width and the title as it is shown.
	function root:LayoutHeaderForTests(width)
		headerWidthOverride = tonumber(width)
		LayoutCenterTop()
		headerWidthOverride = nil
		-- The controls themselves: each one is anchored to its right neighbour (the star is the rightmost), so the smoke run reads
		-- the order from the anchors. pills is nil when the unit selector does not exist.
		local pillsFrame = unitSelector and unitSelector.frame or nil
		return {
			used = lastHeader.used, width = lastHeader.width, room = lastHeader.room,
			title = offersTitle:GetText(), titleWidth = Agio.Theme.Text.Measure(offersTitle, 0) or 0,
			star = favToggleBtn, field = quickQtyBox, size = stackSizeLbl, pills = pillsFrame, titleFrame = offersTitle,
			refreshButton = offersRefreshBtn,
			fieldShown = quickQtyBox:IsShown() == true,
			pillsShown = pillsFrame ~= nil and pillsFrame:IsShown() == true,
			sizeText = stackSizeLbl:IsShown() and stackSizeLbl:GetText() or nil,
		}
	end

	-- Runs a text search in the Buy tab from another API (the item search of the bridge). Switches to the categories
	-- mode when needed, writes the box and runs the same live search as Enter. False in browse mode.
	---@param text string
	---@return boolean searched
	function root:SearchText(text)
		if browseMode then
			return false
		end
		if navMode ~= "categories" then
			SelectMode("categories")
		end
		N.searchBox:SetText(tostring(text or ""))
		searchWasEmpty = GetSearchText() == ""
		RenderNav(true)
		TriggerLiveSearch()
		return true
	end

	-- Selects an item by its id, as a click on its row of the item list does (SelectItem, so its offers are searched and its
	-- Precio and %MKT follow). Used by the quick buy list's row click, through AHFrame.ShowBuyItem. The row object the list
	-- holds is reused when the item is listed; else the item is built as the reagent and top-seller rows are. False when the
	-- id is not an item.
	---@param id number
	---@return boolean selected
	function root:SelectItemById(id, source)
		local num = tonumber(id)
		if not num or num <= 0 then
			return false
		end
		local key = "i:" .. tostring(num)
		local item = nil
		for i = 1, #browseItems do
			if browseItems[i].key == key then
				item = browseItems[i]
				break
			end
		end
		if not item then
			local copper, _, tag = Agio.PriceEngine.GetReference(key, { house = Agio.AH.GetOpenHouseKey() })
			item = BuildItemById(num, nil, (tag == "lowest" and copper) or 0)
		end
		SelectItem(item, false, source)
		return true
	end

	-- The rows the list currently shows, in the displayed order (read only; the tests check the Favoritos list through it).
	function root:GetBrowseItems()
		if N.browseLazy then
			N.MaterializeLazyRows(#N.browseLazy.hits)
		end
		return DisplayedItems()
	end

	-- For the category tests: whether a click on the category would read nothing.
	function root:IsCategoryListedForTests(id)
		return N.IsCategoryListed(id)
	end

	-- For the lazy-list tests: whether the loading rows show.
	function root:IsListLoadingForTests()
		return N.IsListLoading(#browseItems)
	end

	-- For the lazy-list tests: picks an order as the order menu does.
	function root:SetItemOrderForTests(key)
		ApplyItemOrder(key)
	end

	-- For the lazy-list tests: how many rows of the catalogue are built and how many it has.
	function root:BrowseLoadStateForTests()
		return {
			scroll = itemScrollOffset, wheel = N.itemsBox:GetScript("OnMouseWheel"),
			lazy = N.browseLazy ~= nil,
			loaded = N.browseLazy and #N.browseLazy.rows or #browseItems,
			total = N.browseLazy and #N.browseLazy.hits or #browseItems,
			empty = N.shownItemsEmpty,
		}
	end

	-- Offline tests (issue #266): the category rows as the list draws them (the parents and the open subcategories), each with
		-- the count the tree shows beside it.
		function root:CategoryRowsForTests()
			local cats = CategoryTree()
			for i = 1, #cats do
				expandedCats[cats[i].id] = true
			end
			local rows = FlattenCategories()
			local counts = browseMode and CountsOf(CategoryTree(), "browse") or nil
			local out = {}
			for i = 1, #rows do
				out[i] = { id = rows[i].id, name = rows[i].name, count = counts and counts[NodeKey(rows[i])] or nil }
			end
			return out
		end

		-- For the lazy-list tests: switches the buy-list tab the way the mode switch does.
	function root:SelectModeForTests(key)
		if SelectMode then
			SelectMode(key)
		end
	end

	-- The category click of the navigation tree, for the tests: picks the node with this id of the tree and lists it as the click
	-- does. `withoutRedraw` skips the tree's redraw (its counts read the index, which a test may keep unbuilt).
	function root:PickCategoryForTests(id, withoutRedraw)
		local node = FindCategoryNode(CategoryTree(), id)
		if not node then
			return false
		end
		selectedCatId = node.id
		selectedCatFilters = node.filters
		selectedCatImplicitFilter = node.implicitFilter
		SaveBuyCategoryId(selectedCatId)
		if not withoutRedraw then
			RenderNav()
		end
		TriggerLiveSearch()
		return true
	end

	-- Called when the Auction House closes (AHFrame): the session-only list state goes back to its defaults. The item list
	-- takes the default order and "Más vendidos" leaves its hidden view; the saved tab (D16) stays chosen.
	function root:ResetItemSort()
		revealSelection = false
		N.SyncItemOrder(itemOrder)
		topHidden = false
		if navMode ~= lastTab then
			navMode = lastTab
			catScrollOffset = 0
			ResetBrowseList()
			RenderNav()
		end
	end

	-- "Más vendidos" is offered when the open house has sales data (Agio.PriceEngine.HasSalesData): the neutral house
	-- uses its own sales data; browse mode (house closed) stays on the own house. Without data the tab is hidden and a
	-- list on it moves to Categorías without saving, so the saved tab keeps its choice (D16) and comes back when the data
	-- arrive. The answer is asked when the view is built and shown, when the open house changes (AH_HOUSE_CHANGED), when
	-- the provider data change (PRICEBOOK_PUBLISHED), and when the ranking is built: until then the last answer stays.
	local RefreshTopSellersOffered
	RefreshTopSellersOffered = function()
		local house = N.TopSellersHouse()
		local has = Agio.PriceEngine.HasSalesData(RefreshTopSellersOffered, house)
		if has == nil then
			return
		end
		local offered = has
		local changed = offered ~= topSellersOffered
		topSellersOffered = offered
		if not offered then
			if N.topRankingWaiting then
				N.topRankingWaiting = false
				EmitLoading(false)
			end
			N.topFallbackByData = true
			local switching = navMode == "topsellers"
			if changed then
				Agio.Log("debug", "ah.buy", "topsellers.nodata", "Top sellers hidden: no sales data for this house", {
					house = house,
					switched = switching,
				})
			end
			if switching then
				ShowCategories(false)
			elseif changed then
				N.LayoutModeButtons()
				N.SetModeSelected(navMode)
			end
			return
		end
		-- The saved tab comes back after a fallback for lack of sales data (N.topFallbackByData).
		local back = N.topFallbackByData and navMode == "categories" and lastTab == "topsellers"
		N.topFallbackByData = false
		if back then
			Agio.Log("debug", "ah.buy", "topsellers.back", "Top sellers offered again: the sales data arrived, the saved tab comes back", {})
			ShowTopSellers(false)
		elseif changed then
			N.LayoutModeButtons()
			N.SetModeSelected(navMode)
		end
		if navMode == "topsellers" then
			RebuildTopSellerRows()
			RenderItems()
		end
	end
	N.RefreshTopSellersOffered = RefreshTopSellersOffered
	root:HookScript("OnShow", RefreshTopSellersOffered)
	-- The prices kept for the order of a list are dropped as soon as they can have changed, before the lists are read again.
	Agio.Events.On((Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED) or "PRICEBOOK_PUBLISHED", function()
		ListPrices.Forget()
	end)
	Agio.Events.On((Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED) or "HOUSE_PRICES_UPDATED", function(change)
		ListPrices.Forget(type(change) == "table" and change.keys or nil)
	end)
	Agio.Events.On("PRICE_HISTORY_CHANGED", function()
		ListPrices.Forget()
	end)
	-- The provider data change (a pricebook publish) can bring the sales data or take them away while the window is open.
	Agio.Events.On((Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED) or "PRICEBOOK_PUBLISHED", function()
		if root:IsShown() then
			RefreshTopSellersOffered()
		end
		N.RefreshBrowseQuotes()
	end)
	-- House price updates can add a quote for an item that had none when browse mode opened.
	Agio.Events.On((Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.HOUSE_PRICES_UPDATED) or "HOUSE_PRICES_UPDATED", function()
		N.RefreshBrowseQuotes()
	end)
	-- A price read anywhere (a browse, another tab, the Sniper, the lists window): the rows that show the item follow.
	Agio.PriceFeed.Subscribe("ah.buy", {
		frame = root,
		onChange = function(keys)
			ListPrices.Forget(keys)
			if browseMode then
				N.RefreshBrowseQuotes()
				return
			end
			if ListPrices.AnyShown(browseItems, keys) then
				RenderItems()
			end
		end,
	})
	RefreshTopSellersOffered()
	-- Offline tests: asks the sales-data question again now, as on show or on a provider data change.
	function root:RefreshTopSellersOfferedForTests()
		RefreshTopSellersOffered()
	end

	-- The scalable text of the rows: they are measured again when the text scale changes. The heading's height changes
	-- with the text, so the columns below it are placed again before the rows are measured.
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(function()
			LayoutColumns()
			if RenderItems then
				RenderItems()
			end
		end)
	end

	-- The zones of the guided tour (Agio.Tour, UI/Tours/Buy.lua): the frames of this view, read only. A zone that is not
	-- drawn now is hidden, and its step is skipped.
	root.tourParts = {
		search = N.searchBox,
		refresh = N.refreshBtn,
		modes = N.modeSeg.frame,
		tree = N.navBox,
		items = N.itemsBox,
		offers = blocks.table,
		offersEmpty = blocks.empty,
		hint = blocks.hint,
		-- The Comprar button of the first drawn offer row: the rows are built as the offers arrive, so it is read on demand.
		firstBuy = function()
			for i = 1, #offerRows do
				local row = offerRows[i]
				if row and row._buy and row:IsVisible() then
					return row._buy
				end
			end
			return nil
		end,
		bar = flipBar,
		quantity = quickQtyBox,
		unit = unitSelector and unitSelector.frame or nil,
		stackSize = stackSizeLbl,
	}

	-- Guided tour preview helpers (UI/Tours/Buy.lua): select the first visible item (when none is selected), probe up to
	-- three live categories through the normal gate when nothing is known (never in browse mode, never while busy/scan/
	-- sniper runs), wait for the index event and offers, and mark the first offer using the real middle-click path
	-- (ToggleLotRange). Never buys, confirms, posts, writes a preference or overwrites player state.
	N.tourProbe = {
		maxCats = 3,
		timeoutSec = 6,
		active = false,
		state = "idle",
		gen = 0,
		tried = 0,
		catIndex = 0,
		openedCatId = nil,
		internalSelect = false,
		internalMark = false,
		onUpdate = nil,
	}

	function N.NotifyTourProbe(state)
		N.tourProbe.state = state
		local cb = N.tourProbe.onUpdate
		if cb then
			Agio.SafeCall("tour", "probe.update", cb, state)
		end
	end

	function N.CancelTourProbe(reason)
		local p = N.tourProbe
		p.gen = p.gen + 1
		local wasActive = p.active
		p.active = false
		p.internalSelect = false
		p.internalMark = false
		p.state = reason or "cancelled"
		if wasActive then
			Agio.Log("debug", "tour", "probe.cancel", "Buy tour probe cancelled", { reason = p.state })
		end
	end

	function N.TourProbeBlocked()
		if browseMode then
			return true, "browse_mode"
		end
		if not (Agio.AH and Agio.AH.Api and Agio.AH.Api.IsAvailable and Agio.AH.Api.IsAvailable()) then
			return true, "ah_closed"
		end
		local why = RefreshBlockReason()
		if why then
			return true, why
		end
		if N.PriceRefreshRunning() then
			return true, "price_refresh"
		end
		if Gate and type(Gate.CanSend) == "function" then
			local ok, reason = Gate.CanSend("browse")
			if not ok and reason ~= Refusal.THROTTLED then
				return true, reason or "gate_blocked"
			end
		end
		return false, nil
	end

	function N.PickShownForTour()
		if N.browseLazy and itemOrder == N.browseLazy.order and #N.browseLazy.hits > 0 then
			N.MaterializeLazyRows(1)
			local it = N.browseLazy.rows[1]
			if it then
				N.tourProbe.internalSelect = true
				SelectItem(it, false)
				N.tourProbe.internalSelect = false
				return true
			end
		end
		local shown = DisplayedItems()
		if shown and shown[1] then
			N.tourProbe.internalSelect = true
			SelectItem(shown[1], false)
			N.tourProbe.internalSelect = false
			return true
		end
		return false
	end

	function N.TryKnownForTour()
		if N.PickShownForTour() then
			return true
		end
		if navMode == "categories" and (not selectedCatId or selectedCatId == "") and GetSearchText() == "" then
			if topSellersOffered then
				SelectMode("topsellers")
				if N.PickShownForTour() then
					return true
				end
			end
			local tree = CategoryTree()
			for i = 1, #tree do
				local node = tree[i]
				if node and type(node.filters) == "table" and #node.filters > 0 then
					local hits = N.KnownHits(node.filters)
					if hits and #hits > 0 then
						selectedCatId = node.id
						selectedCatFilters = node.filters
						N.tourProbe.openedCatId = node.id
						N.ShowLazyRows(Agio.MODULES.ItemListSort.SortByOrder(N.FirstHits(hits, Agio.MODULES.BrowseIndex.MAX_RESULTS),
							itemOrder, N.HitOrderValue), hits)
						RenderItems()
						if N.PickShownForTour() then
							return true
						end
					end
				end
			end
		end
		return false
	end

	function N.StartTourProbeTimeout(gen)
		local timer = _G.C_Timer
		if timer and type(timer.After) == "function" then
			timer.After(N.tourProbe.timeoutSec, function()
				local p = N.tourProbe
				if p.gen ~= gen or not p.active then
					return
				end
				p.active = false
				Agio.Log("info", "tour", "probe.timeout", "Buy tour probe timed out", { tried = p.tried, state = p.state })
				N.NotifyTourProbe("timeout")
			end)
		end
	end

	function N.TryNextTourCategory(gen)
		local p = N.tourProbe
		if not p.active or p.gen ~= gen then
			return false
		end
		local blocked, why = N.TourProbeBlocked()
		if blocked then
			p.active = false
			Agio.Log("info", "tour", "probe.blocked", "Buy tour probe stopped because AH is busy", { reason = why })
			N.NotifyTourProbe("blocked")
			return false
		end
		if p.tried >= p.maxCats then
			p.active = false
			Agio.Log("info", "tour", "probe.empty", "Buy tour probe exhausted categories", { tried = p.tried })
			N.NotifyTourProbe("empty")
			return false
		end
		local tree = CategoryTree()
		local chosen = nil
		for i = p.catIndex + 1, #tree do
			local node = tree[i]
			if node and type(node.filters) == "table" and #node.filters > 0 then
				chosen = node
				p.catIndex = i
				break
			end
		end
		if not chosen then
			p.active = false
			Agio.Log("info", "tour", "probe.empty", "Buy tour probe found no more categories", { tried = p.tried })
			N.NotifyTourProbe("empty")
			return false
		end
		p.tried = p.tried + 1
		p.state = "waiting_rows"
		p.openedCatId = chosen.id
		selectedCatId = chosen.id
		selectedCatFilters = chosen.filters
		selectedCatImplicitFilter = chosen.implicitFilter
		Agio.Log("info", "tour", "probe.category", "Buy tour probed category", { id = chosen.id, attempt = p.tried })
		RenderNav()
		TriggerLiveSearch()
		N.NotifyTourProbe("waiting_rows")
		return true
	end

	function N.tourProbeOnRowsReady()
		local p = N.tourProbe
		if not p.active or p.state ~= "waiting_rows" then
			return
		end
		if N.PickShownForTour() then
			local hasOffers = selectedItem and type(selectedItem.offers) == "table" and #selectedItem.offers > 0
			if hasOffers then
				p.active = false
				N.NotifyTourProbe("ready")
			else
				N.NotifyTourProbe("waiting_offers")
			end
			return
		end
		N.TryNextTourCategory(p.gen)
	end

	function N.tourProbeOnIndexReady()
		local p = N.tourProbe
		if not p.active or p.state ~= "waiting_index" then
			return
		end
		if N.TryKnownForTour() then
			local hasOffers = selectedItem and type(selectedItem.offers) == "table" and #selectedItem.offers > 0
			if hasOffers or browseMode then
				p.active = false
				N.NotifyTourProbe("ready")
			else
				N.NotifyTourProbe("waiting_offers")
			end
			return
		end
		if browseMode then
			p.active = false
			N.NotifyTourProbe("empty")
			return
		end
		N.TryNextTourCategory(p.gen)
	end

	root.tour = {
		SelectFirstItem = function()
			if selectedItem ~= nil then
				if type(selectedItem.offers) == "table" and #selectedItem.offers > 0 then
					N.tourProbe.state = "ready"
				end
				return true
			end
			if N.TryKnownForTour() then
				local hasOffers = selectedItem and type(selectedItem.offers) == "table" and #selectedItem.offers > 0
				if hasOffers or browseMode then
					N.tourProbe.active = false
					N.tourProbe.state = "ready"
				else
					N.tourProbe.state = "waiting_offers"
				end
				return true
			end
			local p = N.tourProbe
			if p.active then
				return false
			end
			local BI = Agio.MODULES and Agio.MODULES.BrowseIndex
			local indexMissing = not (BI and type(BI.Peek) == "function" and BI.Peek() ~= nil)
			if browseMode then
				if indexMissing then
					p.gen = p.gen + 1
					p.active = true
					p.state = "waiting_index"
					N.StartTourProbeTimeout(p.gen)
					N.NotifyTourProbe("waiting_index")
				else
					p.active = false
					p.state = "empty"
				end
				return false
			end
			if navMode == "categories" and (not selectedCatId or selectedCatId == "") and GetSearchText() == "" then
				local blocked, why = N.TourProbeBlocked()
				if blocked then
					p.active = false
					p.state = "blocked"
					Agio.Log("debug", "tour", "probe.blocked", "Buy tour probe skipped", { reason = why })
					return false
				end
				p.gen = p.gen + 1
				p.active = true
				p.tried = 0
				p.catIndex = 0
				N.StartTourProbeTimeout(p.gen)
				if indexMissing and not (Agio.AH and Agio.AH.Query and Agio.AH.Query.Browse) then
					N.NotifyTourProbe("waiting_index")
					return false
				end
				N.TryNextTourCategory(p.gen)
			end
			return false
		end,
		MarkFirstOffer = function()
			if not selectedItem then
				return false
			end
			-- Preserve any mark the player already has or one already set by the tour.
			if lotBatch ~= nil or N.tourMark ~= nil then
				return true
			end
			local offers = selectedItem.offers
			if type(offers) ~= "table" or #offers == 0 then
				return false
			end
			local prevQty = flipQtyInput and flipQtyInput:GetValue() or 0
			local Lot = Agio.MODULES.BuyLot
			local rows = math.max(1, visibleOfferRows)
			-- Whether a row can take the middle-click mark, and whether its profit batch has a green row that fits on
			-- screen together with it.
			local function Markability(idx)
				local offer = offers[idx]
				if type(offer) ~= "table" then
					return false, false
				end
				local single = BV.IsSingleAuctionRow(selectedItem, offer)
				if not single and not BV.ShowQuantity(selectedItem) then
					return false, false
				end
				local batch = Lot.ProfitBatch(offers, idx)
				if not single and FieldValueOf(batch) == nil then
					return false, false
				end
				for green = idx - 1, math.max(1, idx - rows + 1), -1 do
					if batch.rows[green] ~= nil then
						return true, true
					end
				end
				return true, false
			end

			local first = math.max(1, math.min(#offers, offerScrollOffset + 1))
			local last = math.min(#offers, offerScrollOffset + rows)
			if last < first then
				first, last = 1, math.min(#offers, rows)
			end
			local chosen = nil
			if #offers <= 2 then
				for idx = last, first, -1 do
					local markable = Markability(idx)
					if markable then
						chosen = idx
						break
					end
				end
			else
				local middle = math.floor((first + last) / 2)
				-- Close prices leave no profit on the first page: the search goes on past it (bounded).
				for idx = middle, math.min(#offers, middle + 200) do
					local markable, profitable = Markability(idx)
					if markable and profitable then
						chosen = idx
						break
					end
				end
				if not chosen then
					for idx = last, first, -1 do
						local markable = Markability(idx)
						if markable then
							chosen = idx
							break
						end
					end
				end
			end
			if chosen then
				N.tourProbe.internalMark = true
				ToggleLotRange(offers[chosen])
				N.tourProbe.internalMark = false
				if lotBatch then
					-- Keep the marked row and at least one green row in the visible window.
					local target = lotBatch.last
					local batch = CurrentBatch()
					local green = 0
					for idx = math.min(target - 1, #offers), 1, -1 do
						if batch and batch.rows[idx] ~= nil then
							green = idx
							break
						end
					end
					local loIdx = green > 0 and math.min(green, target) or target
					local hiIdx = green > 0 and math.max(green, target) or target
					if hiIdx - loIdx + 1 <= rows then
						local minOff = math.max(0, hiIdx - rows)
						local maxOff = math.max(0, math.min(loIdx - 1, #offers - rows))
						if offerScrollOffset < minOff then
							offerScrollOffset = minOff
						elseif offerScrollOffset > maxOff then
							offerScrollOffset = maxOff
						end
					end
				end
			end
			if lotBatch ~= nil then
				N.tourMark = { itemKey = selectedItem.key, prevQty = prevQty }
			end
			RenderOffers()
			return true
		end,
		ClearTourMark = function()
			N.CancelTourProbe("ended")
			if not N.tourMark then
				return
			end
			local mark = N.tourMark
			N.tourMark = nil
			if lotBatch and (not selectedItem or selectedItem.key == mark.itemKey) then
				lotBatch = nil
				if flipQtyInput then
					flipQtyInput:SetValue(mark.prevQty or 0)
				end
				RenderOffers()
			end
		end,
		OnOffersReady = function(cb)
			N.tourOffersCb = cb
		end,
		OnProbeUpdate = function(cb)
			N.tourProbe.onUpdate = cb
		end,
		GetProbeState = function()
			return N.tourProbe.state
		end,
		CancelTourProbe = function(reason)
			N.CancelTourProbe(reason)
		end,
		HasData = function()
			if selectedItem ~= nil then
				return true
			end
			if #browseItems > 0 then
				return true
			end
			if N.browseLazy and N.browseLazy.hits and #N.browseLazy.hits > 0 then
				return true
			end
			local BI = Agio.MODULES and Agio.MODULES.BrowseIndex
			if BI and type(BI.Peek) == "function" then
				local idx = BI.Peek()
				if idx and type(idx.items) == "table" and #idx.items > 0 then
					return true
				end
			end
			return false
		end,
		IsMarked = function()
			return lotBatch ~= nil
		end,
		HasTourMark = function()
			return N.tourMark ~= nil
		end,
	}

	return root
end
