local Agio = _G.Agio or {}
_G.Agio = Agio

local SellView = {}
Agio.UI.SellView = SellView

local DURATIONS = { 2, 8, 24 }

-- The Sell tab: the header (title and count), the posting box and the competition below it, in one column to the right
-- of the bags column, with the same three-container geometry as Buy and Sniper (AHFrame's column layout).
local GEOMETRY = Agio.UI.SellBagsPanel.GEOMETRY
-- The posting box (the prototype's .sl-post): 12 px padding, the field row (label line, 4 px gap, 30 px field), 10 px
-- gap, the net line, 12 px padding and the 1 px border. The field row starts 33 px under the card's top border.
local POST_H = 103 -- the posting box without the advisor strip
local POST_PAD_X = 15 -- the inner padding of the posting box and its border
local SMALL_BTN_PAD = 10 -- the padding of a small button and its border (.bt.sm)
local SEG_PAD = 11 -- the padding of a duration option on each side of its label (.sg button)
local FIELD_TOP = 33 -- the 30 px fields start this far under the card's top border
local LABEL_GAP = 7 -- the label sits this far above the field's top edge (its line box and the prototype's 4 px gap)
local COMP_LABEL_GAP = 10 -- the competition label sits 10 px under the posting box, the table 10 px under the label
local COMP_CARD_MIN_H = 250 -- the height of the competition table (ah-sell.js: h 250)
local COMP_MIN_ROWS = 2 -- the competition table always keeps at least this many whole rows under its head
local COMP_HDR_H = 28 -- the table head (.t th)
local COMP_TOP = POST_H + 2 * COMP_LABEL_GAP + 15 -- the table head's top (after the label, 15 px high)
local FLIP_H = 33 -- the advisor strip: the prototype's green quote strip (.sl-adv), 7 px padding, text line, 1 px border
-- The strip is the last line of the posting card (the prototype's .sl-post): 10 px under the deposit line, then the card's
-- 12 px bottom padding. With the strip the card, and everything under it, moves down by STRIP_SHIFT.
local STRIP_TOP = 99
local STRIP_SHIFT = STRIP_TOP + FLIP_H + 13 - POST_H
local NET_GAP = "    " -- between the items of the net line: the prototype's 16 px gap (.sl-net)
local TAG_H = 16 -- the NPC tag pill (.sl-tag): its text line and its padding
local TAG_PAD_X = 6 -- the NPC tag pill's padding on each side of its text (.sl-tag, 0 6px)

local function Text(key, ...)
	return Agio.Strings.T("ah", key, ...)
end

-- The colour escape of a colour (r, g, b in 0-1), for the composed texts of the rows.
local function Hex(c)
	return string.format("|cff%02x%02x%02x", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5))
end

-- The text of one competition cell, as the prototype's offers table draws it (ah-sell.js): VEND. is the plain number of
-- sellers (the player's own offer keeps its mark), and GANANCIA is the profit of one unit after the auction cut, signed and
-- coloured. Every other cell keeps OfferColumns' text. `profit` is nil when the market price is unknown.
-- The profit of one unit of a competing offer: the target price after the auction cut (the middle-click
-- Flip Radar target), less the unit price (copper). The same calculation as FlipRadar.Evaluate.
local function CompRowProfit(offer, netTarget)
	if not netTarget or netTarget <= 0 then
		return nil
	end
	local unit = tonumber(offer.unitPrice) or tonumber(offer.price) or 0
	return netTarget - unit
end

local function CompCellText(key, offer, ctx, profit)
	if key == "owners" then
		local owners = tonumber(offer.ownerCount) or 0
		if owners > 0 then
			return offer.isMine and (tostring(owners) .. " " .. Hex(Agio.Theme.Token("good")) .. Agio.Strings.T("ah", "sell_offer_mine") .. "|r") or tostring(owners)
		end
	elseif key == "flip" then
		if profit == nil then
			return ""
		end
		return Agio.Money.FormatCompact(profit, true)
	end
	return Agio.MODULES.OfferColumns.FormatCell(key, ctx, "")
end

-- Last row of the competition GANANCIA column: the row of the middle-click Flip Radar target. Rows below it, and
-- every row without a target, leave the profit cell empty (the primary click only selects and copies the price).
local function ProfitLastRow(offers, targetPrice)
	local RS = Agio.MODULES and Agio.MODULES.RowSelection
	if RS and type(RS.ProfitLimit) == "function" then
		return RS.ProfitLimit(offers, nil, targetPrice)
	end
	return 0
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		sell_hide_tip = { es = "Ocultar este objeto", en = "Hide this item" },
		sell_summary_flip = {
			es = "|cff0CD272%d uds|r | |cff999999%d lotes|r | |cff999999gasto|r %s | |cff999999ganancia|r |cff0CD29D+%s|r",
			en = "|cff0CD272%d units|r | |cff999999%d lots|r | |cff999999spend|r %s | |cff999999profit|r |cff0CD29D+%s|r",
		},
		sell_summary_quote = { es = "%d uds || cotización %s", en = "Qty %d || net %s" },
		sell_max = { es = "Máx", en = "Max" },
		sell_post = { es = "Publicar", en = "Post" },
		sell_post_confirm = { es = "Confirmar", en = "Confirm" },
		sell_post_no_price = { es = "Indica un precio por unidad.", en = "Enter a price per unit." },
		sell_post_bad_qty = { es = "Indica una cantidad entre 1 y %d.", en = "Enter a quantity from 1 to %d." },
		sell_competition = { es = "COMPETENCIA", en = "COMPETITION" },
		sell_restore = { es = "Restaurar", en = "Restore" },
		sell_bag_locked = { es = "Bloqueado en bolsa — quita el candado desde la bolsa", en = "Locked in bag — unlock it from your bag" },
		sell_title = { es = "Vender", en = "Sell" },
		sell_sub = { es = "%d objetos en bolsas", en = "%d items in bags" },
		sell_sub_hidden = { es = "%d objetos en bolsas · %d ocultos", en = "%d items in bags · %d hidden" },
		sell_qty_label = { es = "Cantidad", en = "Quantity" },
		sell_price_label = { es = "Precio por unidad", en = "Unit price" },
		sell_duration_label = { es = "Duración", en = "Duration" },
		sell_pick_item = { es = "Selecciona un objeto de tus bolsas", en = "Select an item from your bags" },
		sell_net_deposit = { es = "Depósito", en = "Deposit" },
		sell_net_fee = { es = "Comisión", en = "Fee" },
		sell_net_net = { es = "Neto", en = "Net" },
		sell_offer_mine = { es = "Tuya", en = "Yours" },
		sell_npc_gain = { es = "|cffFF4D4DAl vender al NPC ganas %s más|r", en = "|cffFF4D4DSelling to the NPC pays you %s more|r" },
		sell_npc_tag = { es = "NPC", en = "NPC" },
		sell_item_fallback = { es = "Objeto #%s", en = "Item #%s" },
		sell_no_bag_items = { es = "No hay objetos vendibles en bolsas.", en = "No sellable items in your bags." },
		sell_no_hidden_items = { es = "No hay objetos ocultados.", en = "No hidden items." },
		sell_post_started = {
			es = "Publicando %s x%s a %s/u",
			en = "Posting %s x%s at %s/u",
		},
		sell_npc_pays_more = {
			es = "El NPC paga %s; en subasta quedarían %s netos. Pulsa Confirmar para publicar igual.",
			en = "The NPC pays %s; the auction would net %s. Press Confirm to post anyway.",
		},
	})
end

--- The Sell view (SellView.Create): its root frame and the methods the Auction House window and the tests call on it.
---@class AHSellView: Frame
---@field tourParts table<string, Frame|FontString|nil> the zones the guided tour lights (UI/Tours/Sell.lua)
---@field OnCountChanged fun()|nil called when the number of items ready to sell changes
---@field SellableCount fun(self: AHSellView): number|nil
---@field SetColumnWidths fun(self: AHSellView, leftW: number, sideW: number)
---@field SetSideWidth fun(self: AHSellView, sideW: number)
---@field CancelParkedQuery fun(self: AHSellView, reason: string): boolean
---@field QuickRefresh fun(self: AHSellView)
---@field Refresh fun(self: AHSellView)
---@field GetSelectedItem fun(self: AHSellView): table|nil
---@field SelectItemForTests fun(self: AHSellView, item: table)
---@field QuantityBoxForTests fun(self: AHSellView): AgioKitInlineField
---@field PriceBoxForTests fun(self: AHSellView): table
---@field RefreshButtonForTests fun(self: AHSellView): table
---@field PriceRefreshForTests fun(self: AHSellView): AHPriceRefreshRun
---@field GetBagItems fun(self: AHSellView): table
---@field GetBagRowPrices fun(self: AHSellView): table

--- An offer row of the Sell view's competition list (pooled).
---@class AHSellCompRow: Button
---@field _rule Texture
---@field _bg Texture
---@field _bar Texture
---@field _cells table
---@field _view Frame
---@field _buy AHOfferBuyButton

--- A bag row of the Sell view's item list (pooled): the icon, the name with its count, the price; the hide and restore buttons.
---@class AHSellBagRow: AHListRow
---@field _favBtn Button the favorite ribbon (FavoriteRibbon, #250)
---@field _favBase Texture the dark edge under the ribbon
---@field _favTex Texture the ribbon
---@field _favAllowed boolean|nil the row shows the ribbon at all
---@field _favOn boolean|nil the item is a favorite
---@field _icoBox Frame
---@field _qty FontString
---@field _bg Texture
---@field _bar Texture the accent bar of the selected row
---@field _rule Texture the rule under the row
---@field _ico Texture
---@field _name FontString
---@field _price FontString
---@field _tag FontString the NPC tag text: shown on the rows the NPC pays more for
---@field _tagBox Frame the NPC tag pill behind the text (the theme's bad badge)
---@field _tipHit Frame
---@field _hideBtn AgioIgnoreButton
---@field _restoreBtn AgioIgnoreButton
---@field _bagItem table|nil the bag item the row shows (nil for a hidden row)
---@field _tipItem table|nil the item its tooltip shows

---@param parent Frame
---@param sideChart AHSideChartPanel
---@param executePurchase fun(request: table) Agio.AH.Purchase.Execute: every purchase goes through it
---@return AHSellView
function SellView.Create(parent, sideChart, executePurchase)
	local Theme = Agio.Theme
	local FlipRadar = Agio.MODULES.FlipRadar
	local OfferColumns = Agio.MODULES.OfferColumns
	local GridHScroll = Agio.UI.GridHScroll

	local root = CreateFrame("Frame", nil, parent)
	---@cast root AHSellView
	root:SetAllPoints()
	-- Built when the Auction House opens, before its tab is shown: the view starts hidden, so the selection it makes while
	-- it is built (the first bag item) sends no search. The tab's first show loads that listing (see RequestListing).
	root:Hide()

	local radar = FlipRadar.New()
	local bagItems = {}
	-- Item key -> cheapest live unit price read in the open house: the core's one map (Agio.PriceFeed), 0 when none is for sale.
	local livePrices = Agio.PriceFeed.Live()
	local selectedItem = nil
	local userEditedPrice = false
	-- The player's price line of the competition list (SellPriceHint): its list position and the rows the list draws, and
	-- whether the next draw slides that line (a row copied its price).
	local hint = {}
	local UpdateNetLine -- defined below; the quantity and the price fields call it when a value is committed
	local RefreshPostingStrip -- defined below the layout: the quote strip under the posting box
	local advisorActive = false -- the strip shows an advisor (Flip Radar, or a clicked offer): the posting quote waits
	local durIndex = 2 -- 8h (WoW Forever default)
	local bagRows = {}
	local compRows = {}
	local compSelection = nil -- offer painted by a left click (blue), cleared on item change
	local bagScrollOffset = 0
	local visibleBagRows = 12
	local lastBagsW = -1
	local compScrollOffset = 0
	local visibleCompRows = 14
	local showHidden = false
	local lastHidden = nil
	local revealSelection = false
	-- The price of a bag row: the current AH minimum, GetPrice's lowest (today's observed
	-- lowest first, then the pricebook's and the recent ones). Without a lowest it is the reference (market, else lowest).
	-- Read only through Agio.PriceEngine.
	local function BagPrice(item)
		local PE = Agio.PriceEngine
		if not PE then
			return nil
		end
		-- A live search answer of the item (selecting it for sale) updates its row price first; without one, the market
		-- price (the prototype's list shows it, ah-sell.js `money(it.mkt)`), the lowest only when no market is known.
		local live = item.key and livePrices[item.key] or nil
		if live and live > 0 then
			return live
		end
		return (PE.GetReference(item.key or item.id, { market = true, house = Agio.AH.GetOpenHouseKey() }))
	end
	-- The unit price a bag item opens on, the one Publicar posts: the lowest price for sale, the player's own included, of the
	-- item's variant (SellPlanner.OpeningPrice, #160). The market price when the answer is in with no offer; while the answer is
	-- on its way, the lowest price known in this visit. Market and list prices are read through Agio.PriceEngine only.
	local function InitialUnitPrice(it)
		local PE = Agio.PriceEngine
		local market, _, tag = nil, nil, nil
		if PE then
			market, _, tag = PE.GetReference(it.key or it.id, { market = true, house = Agio.AH.GetOpenHouseKey() })
		end
		local typical = (tag == "typical") and market or nil
		local remembered = it.key and livePrices[it.key] or nil
		-- An empty list drawn while the answer is awaited is not an answer (offersAwaited, set by the competition list).
		local offers = it.offers
		if it.offersAwaited then
			offers = nil
		end
		return Agio.MODULES.SellPlanner.OpeningPrice(offers, Agio.AH.Query.VariantOf(it.itemKey), typical, remembered, BagPrice(it))
	end
	-- The unit price the NPC mark of a row compares: the cheapest offer or the price read in this visit, else the latest lowest
	-- Agio knows of the open house, else the price the item opens on. The same for a row that is selected and one that is not.
	local function MarkUnitPrice(it)
		local live = it.key and livePrices[it.key] or nil
		if (it.offers and #it.offers > 0) or (it.offers and not it.offersAwaited) or (live and live > 0) then
			return InitialUnitPrice(it)
		end
		local PE = Agio.PriceEngine
		if PE then
			local lowest, _, tag = PE.GetReference(it.key or it.id, { house = Agio.AH.GetOpenHouseKey() })
			if tag == "lowest" and lowest and lowest > 0 then
				return lowest
			end
		end
		return InitialUnitPrice(it)
	end
	-- The posting of this view, one at a time: { key, name, index, at, advance, awaitingConfirm, qty, unitPrice, duration }.
	-- Two phases. awaitingConfirm = true: the client holds the posting for the player's confirmation, nothing is in flight
	-- and Publicar reads Confirmar (its click confirms it). awaitingConfirm = false: the posting is in flight, from the moment
	-- the bridge accepts it until AUCTION_HOUSE_AUCTION_CREATED confirms it, a posting error ends it, or the long safety
	-- timeout (POST_SAFETY_TIMEOUT_SEC) gives up on it (see SettlePendingPost); Publicar is disabled meanwhile.
	-- AUCTION_HOUSE_AUCTION_CREATED advances the selection only when `advance` is still set and the record is fresh
	-- (POST_ADVANCE_WINDOW), so a failed posting never moves the selection.
	local pendingPost = nil
	local POST_ADVANCE_WINDOW = 20
	-- A posting in flight waits this long for AUCTION_HOUSE_AUCTION_CREATED or a posting error before Publicar comes back
	-- on its own, so the button never stays stuck. The generic busy timeout (AH_BUSY_TIMEOUT, 5 s) does not end it.
	local POST_SAFETY_TIMEOUT_SEC = 20
	-- The flight of the last accepted posting (#256): { key, start, at }. A stack posted in parts flies each confirmation from
	-- the place of the first one, for FLIGHT_WINDOW seconds after the last of them.
	local FLIGHT_WINDOW = 20
	local lastFlight = nil
	local BAG_ROW_H = 30 -- the bag row is the variation's row height (the prototype's `.sl-row`, var(--rowh)), read at each draw
	local SCROLL_W = 6 -- the scroll bar of the bags and of the competition, at the right edge of their box
	local COMP_ROW_H = Theme.Num("rowh") or 30 -- the prototype's competition row (.tb tr, 30 px)

	local SELL_COLOR_SELECT = { 0.20, 0.48, 0.95 }
	local SELL_COLOR_RADAR = { 0.05, 0.82, 0.45 }

	-- One click paints one competition row. The old "Resaltado al pulsar una oferta" cycle is gone;
	-- middle click only marks the Flip Radar and only in Goblin Mode.
	local function CompPaintSet(offers)
		local RS = Agio.MODULES and Agio.MODULES.RowSelection
		if RS and compSelection and type(RS.Range) == "function" then
			return RS.Range(offers, compSelection, "single")
		end
		return {}
	end

	-- The left column (sellable bags, hidden items, undo banner) is SellBagsPanel's. It reads the view only through S.
	local function ValidOrderKey(value)
		local keys = Agio.MODULES.ItemListSort.ORDERS
		for i = 1, #keys do
			if keys[i] == value then
				return value
			end
		end
		return ""
	end
	local sellLayout = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah") or {}
	local sellOrder = ValidOrderKey(sellLayout.sellOrder)
	local sellOrderDir = Agio.MODULES.ItemListSort.ValidDir(sellOrder, sellLayout.sellOrderDir)
	-- Declared before S: its functions call them, and Lua binds a local only after its declaration.
	local N, RenderBags
	local S = {
		ShowHidden = function() return showHidden end,
		LastHidden = function() return lastHidden end,
		SetSellOrder = function(key)
			local nextKey, nextDir = Agio.MODULES.ItemListSort.NextOrder(sellOrder, sellOrderDir, ValidOrderKey(key))
			sellOrder, sellOrderDir = nextKey, nextDir
			if Agio.Config and Agio.Config.SaveLayout then
				Agio.Config.SaveLayout("ah", { sellOrder = sellOrder, sellOrderDir = sellOrderDir })
			end
			N.SyncSellOrder(sellOrder, sellOrderDir)
			revealSelection = true
			RenderBags()
		end,
	}
	N = Agio.UI.SellBagsPanel.Create(root, S)
	-- Header: the title and the count of the bags, above the columns (the prototype's `.hd`).
	do
		local titleFs = Theme.CreateText(root, "h2", "text")
		Theme.Heading.SetTitle(titleFs, function() return Text("sell_title") end)
		N.subFs = Theme.CreateText(root, "body", "dim")
		N.subFs:SetWordWrap(false)
		function N.PlaceHeading()
			Theme.Heading.Place(root, titleFs, N.subFs, GEOMETRY.left)
			N.Place()
		end
		N.PlaceHeading()
	end

	-- Main column: the posting box, the competition label and table (the prototype's `.sl-main`). It has no frame of its own.
	local columnGap = Theme.Num("gap") or 14
	-- The aside is the price panel of Buy, for the picked bag item (sideChart). AHFrame sets both widths through SetColumnWidths.
	local leftWidth, sideWidth = GEOMETRY.width, 0
	local center = CreateFrame("Frame", nil, root)
	center:SetPoint("TOPLEFT", N.left, "TOPRIGHT", columnGap, 0)
	center:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -sideWidth, 0)
	center:SetClipsChildren(true)

	-- The posting box: the prototype's `.sl-post` (a panel, 12 px 14 px padding). Its fields sit under their labels.
	local postBar = CreateFrame("Frame", nil, center)
	postBar:SetHeight(POST_H)
	postBar:SetPoint("TOPLEFT", 0, 0)
	postBar:SetPoint("TOPRIGHT", 0, 0)
	postBar:SetClipsChildren(true)
	Theme.Paint(postBar, "panel")
	local qtyBox = Agio.Kit.CreateInlineNumber(postBar, {
		mode = "integer",
		min = 1,
		value = 1,
		-- The prototype's quantity input (.sl-f input, w 84): a wide box with the value in it.
		minWidth = 84,
		maxWidth = 84,
		size = 12,
		onCommit = function()
			UpdateNetLine()
		end,
	})
	qtyBox:SetPoint("TOPLEFT", POST_PAD_X, -FIELD_TOP)
	-- The value sits in the middle of its 30 px field, as the prototype's .fd input (align-items: center), 1 px under
	-- the coin values' line so both rows share the same baseline.
	qtyBox.editBox:ClearAllPoints()
	qtyBox.editBox:SetPoint("TOPLEFT", qtyBox, "TOPLEFT", 0, -1)
	qtyBox.editBox:SetPoint("BOTTOMRIGHT", qtyBox, "BOTTOMRIGHT", 0, -1)
	qtyBox.editBox:SetJustifyV("MIDDLE")
	-- Each keystroke of the quantity repaints Publicar and its quote: a blank or zero box disables it (PostBlockReason). The
	-- field itself commits only on Enter or on leaving it, so this hook is the one that sees the typing.
	qtyBox.editBox:HookScript("OnTextChanged", function(_, userInput)
		if userInput then
			UpdateNetLine()
		end
	end)
	do
		local qtyLbl = Theme.CreateText(postBar, "caps", "muted")
		Theme.Text.SetComposed(qtyLbl, function() return Theme.Text.Caps(Text("sell_qty_label")) end)
		qtyLbl:SetPoint("BOTTOMLEFT", qtyBox, "TOPLEFT", 0, LABEL_GAP)
	end

	-- The row is aligned to the bottom of the 30 px fields (the prototype's `.sl-bar` align-items: flex-end).
	local maxBtn = Theme.Button.Create(postBar, { text = Text("sell_max"), variant = "small", width = 40, height = 24 })
	maxBtn:SetPoint("BOTTOMLEFT", qtyBox, "BOTTOMRIGHT", 10, 1)
	local function FitMaxButton()
		local width = (Theme.MeasureText(maxBtn._label, 23) or 23) + 2 * SMALL_BTN_PAD
		maxBtn._twPinnedWidth = width
		maxBtn:SetWidth(width)
	end
	FitMaxButton()

	-- The unit price in three boxes, gold, silver and copper (the prototype's `.coins`). Every keystroke the player types
	-- counts as an edit and refreshes the net line at once; a value set by the window (the cheapest offer) does not.
	local RenderComp
	local priceInput = Theme.Fields.CreateMoneyInput(postBar, { height = 30 })
	priceInput:SetPoint("BOTTOMLEFT", maxBtn, "BOTTOMRIGHT", 10, -1)
	for _, box in ipairs({ priceInput.gold, priceInput.silver, priceInput.copper }) do
		box:HookScript("OnTextChanged", function(_, userInput)
			local flipped = userInput and not userEditedPrice
			if userInput then
				userEditedPrice = true
			end
			UpdateNetLine()
			if flipped and selectedItem then
				RenderComp()
			end
		end)
	end
	do
		local priceLbl = Theme.CreateText(postBar, "caps", "muted")
		Theme.Text.SetComposed(priceLbl, function() return Theme.Text.Caps(Text("sell_price_label")) end)
		priceLbl:SetPoint("BOTTOMLEFT", priceInput, "TOPLEFT", 0, LABEL_GAP)
	end
	-- The bar hides: the price is emptied and the next item's price is filled from the market again.
	postBar:HookScript("OnHide", function()
		userEditedPrice = false
		priceInput:SetCopper(0)
	end)

	-- The duration: a segment of the three posting durations (the prototype's `.sg`, 30 px high with its border), the
	-- chosen one active. The box holds the three 28 px options inside its 1 px rule, bottom-aligned with the fields.
	local durSeg = CreateFrame("Frame", nil, postBar)
	durSeg:SetHeight(30)
	durSeg:SetPoint("BOTTOMLEFT", priceInput, "BOTTOMRIGHT", 10, 0)
	Theme.Paint(durSeg, "field")
	durSeg:SetClipsChildren(true)
	local durBtns = {}
	local PaintDuration
	for i = 1, #DURATIONS do
		local btn = Theme.Button.Create(durSeg, { text = tostring(DURATIONS[i]) .. "h", role = "seg", width = 40, height = 28 })
		btn:SetScript("OnClick", function()
			durIndex = i
			PaintDuration()
			-- The deposit follows the duration, and the NPC marks of the list follow the deposit.
			RenderBags()
			UpdateNetLine()
		end)
		durBtns[i] = btn
	end
	-- The options side by side, each one as wide as its label at the current text scale and its padding.
	local function LayoutDurations()
		local x = 1
		for i = 1, #durBtns do
			local btn = durBtns[i]
			local width = (Theme.MeasureText(btn._label, 18) or 18) + 2 * SEG_PAD
			btn._twPinnedWidth = width
			btn:SetWidth(width)
			btn:ClearAllPoints()
			btn:SetPoint("TOPLEFT", durSeg, "TOPLEFT", x, -1)
			x = x + width
		end
		durSeg:SetWidth(x + 1)
	end
	LayoutDurations()
	PaintDuration = function()
		for i = 1, #durBtns do
			Theme.SetButtonActive(durBtns[i], i == durIndex)
		end
	end
	PaintDuration()
	do
		local durLbl = Theme.CreateText(postBar, "caps", "muted")
		Theme.Text.SetComposed(durLbl, function() return Theme.Text.Caps(Text("sell_duration_label")) end)
		durLbl:SetPoint("BOTTOMLEFT", durSeg, "TOPLEFT", 0, LABEL_GAP)
	end

	-- Publicar / Confirmar follows the duration segment (the prototype's `.sl-bar`, the primary button).
	-- The primary button with its send icon (the prototype's `.bt.p` with the send glyph).
	local postBtn = Theme.Button.Create(postBar, { text = Text("sell_post"), variant = "primary", icon = "send", width = 74, height = 30 })
	postBtn:SetPoint("BOTTOMLEFT", durSeg, "BOTTOMRIGHT", 10, 0)
	-- The label changes in place while the NPC-pays-more warning is armed ("Confirmar"): Publicar and Confirmar share the
	-- width of the wider one, so the button never moves. The send icon with its gap (20 px) and the button's padding
	-- (30 px) are added to each label; Kit.FitButtonToLabels pads the label alone, which would leave the icon no room.
	local POST_ICON_PAD = 50
	local POST_ICON_PAD_MIN = 32 -- icon (14) + gap (6) + tight side padding (6 + 6)
	local POST_NOICON_PAD_MIN = 12 -- tight side padding (6 + 6) when the send icon is dropped
	local BAR_GAP = 10
	local BAR_GAP_MIN = 6
	local QTY_W_DEF = 84
	local QTY_BOX_PAD = 12
	local PRICE_GOLD_DEF, PRICE_PART_DEF, PRICE_COIN_GAP = 76, 50, 4
	local PRICE_BOX_CHROME = 28 -- 8 px left inset + 20 px right room for the coin letter
	local LayoutCompArea ---@type fun(hasStrip: boolean)|nil
	local SyncCompBoxSize ---@type fun()|nil
	local RelayoutColumn ---@type fun()|nil
	local flipBar ---@type Frame|nil
	local compLayout = {
		areaBusy = false, -- inside LayoutCompArea (guards anchors and size changes in the middle of the layout)
		boxBusy = false, -- inside SyncCompBoxSize's redraw
		columnBusy = false, -- inside a resize trigger (guards repeated layout from one client resize)
		renderBusy = false, -- inside RenderComp
		maxOff = 0, -- the last scroll position of the competition list, as last drawn
		textSize = nil, -- the text size the competition rows were last drawn at (the "Tu precio" slot follows it, #264)
		lastColW = nil, -- the column (center) size the competition area was last laid out for
		lastColH = nil,
		lastPostW = nil, -- the posting box width last laid out (catches the width before the column reports it)
		lastStrip = nil,
		boxW = -1, -- the competition box size last synced with its visible row count
		boxH = -1,
	}
	-- Runs fn with a busy flag set and always clears it: an error is raised again, and it never leaves the layout blocked.
	function compLayout.Guarded(flag, fn, ...)
		local was = compLayout[flag]
		compLayout[flag] = true
		local ok, err = pcall(fn, ...)
		compLayout[flag] = was
		if not ok then
			error(err, 0)
		end
	end
	local lastQtyDigits = 4

	-- Digits of the largest quantity the field can take now (the selected item's stock or posting cap), never less than 4.
	local function QtyMaxDigits()
		local stock = selectedItem and tonumber(selectedItem.bagQty) or 0
		local def = selectedItem and tonumber(Agio.MODULES.SellPlanner.PostDefaultQty(selectedItem)) or 0
		local largest = math.max(0, math.floor(math.max(stock, def)))
		return math.max(4, #tostring(largest))
	end

	local function FitPostButton()
		postBtn._twPinnedWidth = Agio.Kit.LabelsWidth({ Text("sell_post"), Text("sell_post_confirm") }, 74, POST_ICON_PAD, "button_on")
		postBtn:Fit()
	end
	FitPostButton()

	-- Keeps quantity, Max, price, duration and Publicar on one line in that order. When room is short, gives up space in
	-- order: gaps (10 -> 6 px), button spare padding, quantity and price widths (down to their longest real values), then
	-- the button itself: icon and text, text alone, the icon alone (a square of ICON_ONLY_W px). Wraps Publicar to a
	-- second line only as the last resort, when even the icon alone cannot fit on one line. Returns the height the second
	-- line adds to the box (0 on one line).
	local function LayoutPostBar()
		local ICON_ONLY_W = 30 -- the square button of the icon alone
		local postLabels = { Text("sell_post"), Text("sell_post_confirm") }
		local postWDef = Agio.Kit.LabelsWidth(postLabels, 74, POST_ICON_PAD, "button_on")
		local postWTight = Agio.Kit.LabelsWidth(postLabels, 0, POST_ICON_PAD_MIN, "button_on")
		local postWNoIcon = Agio.Kit.LabelsWidth(postLabels, 0, POST_NOICON_PAD_MIN, "button_on")
		local qtySample = string.rep("9", QtyMaxDigits())
		local qtyMin = Agio.Kit.LabelsWidth({ qtySample }, 32, QTY_BOX_PAD, "body")
		local maxGoldText = tostring(Agio.Money and Agio.Money.MAX_GOLD or 214748)
		local goldMin = math.min(PRICE_GOLD_DEF, Agio.Kit.LabelsWidth({ maxGoldText }, 44, PRICE_BOX_CHROME, "body"))
		local partMin = math.min(PRICE_PART_DEF, Agio.Kit.LabelsWidth({ "99" }, 36, PRICE_BOX_CHROME, "body"))

		local gap = BAR_GAP
		local postW = postWDef
		local showIcon = true
		local showLabel = true
		local qtyW = QTY_W_DEF
		local goldW = PRICE_GOLD_DEF
		local partW = PRICE_PART_DEF
		local maxW = maxBtn:GetWidth() or 40
		local durW = durSeg:GetWidth() or 117
		local room = (postBar:GetWidth() or 0) - 2 * POST_PAD_X

		local function RowWidth()
			local priceW = goldW + 2 * partW + 2 * PRICE_COIN_GAP
			return qtyW + gap + maxW + gap + priceW + gap + durW + gap + postW
		end

		local wraps = false
		if room > 0 and RowWidth() > room then
			-- 1. Shrink the four gaps from 10 px down to 6 px.
			local gapDrop = math.min(gap - BAR_GAP_MIN, math.ceil((RowWidth() - room) / 4))
			gap = gap - math.max(0, gapDrop)
			-- 2. Give up the button's spare padding.
			if RowWidth() > room and postW > postWTight then
				postW = math.max(postWTight, postW - (RowWidth() - room))
			end
			-- 3. Narrow quantity, then silver/copper and gold, down to what their longest real values need.
			if RowWidth() > room and qtyW > qtyMin then
				qtyW = math.max(qtyMin, qtyW - (RowWidth() - room))
			end
			if RowWidth() > room and (partW > partMin or goldW > goldMin) then
				local each = math.min(partW - partMin, math.ceil((RowWidth() - room) / 2))
				if each > 0 then
					partW = partW - each
				end
				if RowWidth() > room and goldW > goldMin then
					goldW = math.max(goldMin, goldW - (RowWidth() - room))
				end
			end
			-- 4. Drop the button's send icon: the text alone.
			if RowWidth() > room then
				showIcon = false
				postW = math.min(postW, postWNoIcon)
			end
			-- 5. Drop the label too: the send icon alone, in a square button.
			if RowWidth() > room then
				showIcon = true
				showLabel = false
				postW = ICON_ONLY_W
			end
			-- 6. Last resort: Publicar moves to a second line under quantity. Restore the full button (padding, icon and
			--    label) and squeeze only the first line (without the button) to stay inside the column.
			if RowWidth() > room then
				wraps = true
				gap = BAR_GAP
				postW = postWDef
				showIcon = true
				showLabel = true
				qtyW = QTY_W_DEF
				goldW = PRICE_GOLD_DEF
				partW = PRICE_PART_DEF
				local function Line1Width()
					local priceW = goldW + 2 * partW + 2 * PRICE_COIN_GAP
					return qtyW + gap + maxW + gap + priceW + gap + durW
				end
				if Line1Width() > room then
					local l1GapDrop = math.min(gap - BAR_GAP_MIN, math.ceil((Line1Width() - room) / 3))
					gap = gap - math.max(0, l1GapDrop)
					if Line1Width() > room and qtyW > qtyMin then
						qtyW = math.max(qtyMin, qtyW - (Line1Width() - room))
					end
					if Line1Width() > room and (partW > partMin or goldW > goldMin) then
						local each = math.min(partW - partMin, math.ceil((Line1Width() - room) / 2))
						if each > 0 then
							partW = partW - each
						end
						if Line1Width() > room and goldW > goldMin then
							goldW = math.max(goldMin, goldW - (Line1Width() - room))
						end
					end
				end
			end
		end

		qtyBox:SetWidth(qtyW)
		if priceInput.SetPartWidths then
			priceInput:SetPartWidths(goldW, partW)
		end
		maxBtn:ClearAllPoints()
		maxBtn:SetPoint("BOTTOMLEFT", qtyBox, "BOTTOMRIGHT", gap, 1)
		priceInput:ClearAllPoints()
		priceInput:SetPoint("BOTTOMLEFT", maxBtn, "BOTTOMRIGHT", gap, -1)
		durSeg:ClearAllPoints()
		durSeg:SetPoint("BOTTOMLEFT", priceInput, "BOTTOMRIGHT", gap, 0)
		postBtn._twPinnedWidth = postW
		if postBtn.SetLabelShown then
			postBtn:SetLabelShown(showLabel)
		end
		if postBtn.SetIconShown then
			postBtn:SetIconShown(showIcon)
		end
		N.SyncPostIcon()
		postBtn:Fit()
		Agio.UI.SellPriceHint.RefreshReason()
		postBtn:ClearAllPoints()
		if wraps then
			postBtn:SetPoint("TOPLEFT", qtyBox, "BOTTOMLEFT", 0, -BAR_GAP)
			return 30 + BAR_GAP
		end
		postBtn:SetPoint("BOTTOMLEFT", durSeg, "BOTTOMRIGHT", gap, 0)
		return 0
	end
	-- The rows of the competition list are placed by the height of the "Tu precio" slot, which follows the text size (#264):
	-- a size they were not drawn at places them again. Only on screen; a hidden view does it when it is shown.
	local function RedrawForTextSize()
		if RenderComp and root:IsShown() and compLayout.textSize ~= Theme.Text.FontOffset() then
			RenderComp()
		end
	end
	Theme.OnFontsChanged(function()
		compLayout.Guarded("columnBusy", function()
			FitMaxButton()
			LayoutDurations()
			FitPostButton()
			N.PlaceHeading()
		end)
		if LayoutCompArea then
			LayoutCompArea(flipBar ~= nil and flipBar:IsShown() == true)
		end
		RedrawForTextSize()
	end)
	-- The competition area follows both dimensions of the column: its width (also reported by the posting box) and its
	-- height (a vertical resize of the window only changes the height).
	postBar:HookScript("OnSizeChanged", function()
		if RelayoutColumn then
			Theme.Window.Resized(center, "sell.column", RelayoutColumn)
		end
	end)
	center:HookScript("OnSizeChanged", function()
		if RelayoutColumn then
			Theme.Window.Resized(center, "sell.column", RelayoutColumn)
		end
	end)

	-- The net line under the fields (the prototype's `.sl-net`, 12 px, 69 px from the top: 12 px, a label, 2 px, the 30 px
	-- fields and 10 px). The reason of a disabled Publicar is its tooltip, not a line here.
	local netLine = Theme.CreateText(postBar, "small", "muted")
	local function PlaceNetLine(extra)
		netLine:ClearAllPoints()
		netLine:SetPoint("TOPLEFT", POST_PAD_X, -(74 + extra))
		netLine:SetPoint("TOPRIGHT", -POST_PAD_X, -(74 + extra))
	end
	PlaceNetLine(0)
	netLine:SetJustifyH("LEFT")
	netLine:SetWordWrap(false)

	-- The competition label (the prototype's `.sl-cmp`, the uppercase `.lb`), under the posting box.
	local compTop = CreateFrame("Frame", nil, center)
	compTop:SetHeight(15)
	compTop:SetPoint("TOPLEFT", 0, -(POST_H + COMP_LABEL_GAP))
	compTop:SetPoint("TOPRIGHT", 0, -(POST_H + COMP_LABEL_GAP))

	local compTitle = Theme.CreateText(compTop, "caps", "muted")
	compTitle:SetPoint("LEFT", 0, 0)
	compTitle:SetText(Text("sell_competition"))


	local function AlertWarn(message)
		-- Toast, not a modal: routine sell hints never cover the window.
		Agio.Kit.Notify(message, "warn")
	end

	-- The advisor strip: the last line of the posting card (see LayoutCompArea), 14 px in from the card's sides, as the
	-- prototype's .sl-adv. Its fill and its four rules take the colour of the advisor (PaintFlipStrip).
	flipBar = CreateFrame("Frame", nil, postBar)
	flipBar:SetHeight(FLIP_H)
	flipBar:SetPoint("TOPLEFT", POST_PAD_X, -STRIP_TOP)
	flipBar:SetPoint("TOPRIGHT", -POST_PAD_X, -STRIP_TOP)
	flipBar:SetClipsChildren(true)
	local flipBg = flipBar:CreateTexture(nil, "BACKGROUND", nil, -1)
	flipBg:SetAllPoints()
	local flipRules = {}
	for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
		local rule = flipBar:CreateTexture(nil, "OVERLAY")
		if side == "TOP" or side == "BOTTOM" then
			rule:SetHeight(1)
			rule:SetPoint(side .. "LEFT")
			rule:SetPoint(side .. "RIGHT")
		else
			rule:SetWidth(1)
			rule:SetPoint(side == "LEFT" and "TOPLEFT" or "TOPRIGHT")
			rule:SetPoint(side == "LEFT" and "BOTTOMLEFT" or "BOTTOMRIGHT")
		end
		flipRules[#flipRules + 1] = rule
	end
	---@param bg number[] the fill (r, g, b, a)
	---@param edge number[] the rules (r, g, b, a)
	local function PaintFlipStrip(bg, edge)
		Agio.Theme.Color(flipBg, "fill", bg[1], bg[2], bg[3], bg[4])
		for _, rule in ipairs(flipRules) do
			Agio.Theme.Color(rule, "line", edge[1], edge[2], edge[3], edge[4])
		end
	end
	flipBar:Hide()

	-- The advisor is informational only: no buttons live in it. Clearing the Flip Radar is done with
	-- the middle click on the same row (toggle), as in the Buy tab.
	local flipSummary = Theme.CreateText(flipBar, "small", "good")
	flipSummary:SetPoint("LEFT", 13, 0)
	flipSummary:SetPoint("RIGHT", flipBar, "RIGHT", -8, 0)
	flipSummary:SetJustifyH("LEFT")
	flipSummary:SetWordWrap(false)

	-- Searches of the selected item. A player search (R, a click on a row) is sent now, or parked in the gate's one slot
	-- (Gate.ParkUser) when the client refuses it; it replaces a parked automatic search. An automatic search (after a
	-- posting, a bag refresh, a purchase reload, the first listing of the auto-selected item) never goes ahead of a waiting
	-- request: the gate holds it behind a parked player request, or drops it when that request searches the same item.
	-- Among automatic searches the latest wins, and the gate counts the ones it replaced (search.collapsed).
	local Refusal = Agio.Enums.PurchaseRefusal
	local AUTOMATIC_SEARCH = { auto = true, post = true, bag = true, reload = true }
	-- True while a search of this list waits in the gate (CancelParkedQuery drops it when the tab is left).
	local sellParked = false
	-- Item ids (Agio.ItemKey.ToID): the item whose search was sent or parked and not answered yet (cleared when the tab is
	-- hidden: an answer that arrives then is lost, so the next show asks again), and the item whose answer is on screen.
	local pendingId = nil
	local answeredId = nil

	-- The non-blocking "updating" mark of the status bar while the competition search answers over offers already on screen.
	-- The answer clears it, the view's hide and the Auction House closing clear it, and a timer of 4 s does too (as the Buy
	-- tab's loading label does), so a search that never answers leaves no mark behind.
	-- The mark is cleared only when this tab set it: the status bar may carry a label of the Buy tab's search still pending.
	local updatingSeq = 0
	local updatingOn = false
	local function ClearUpdating()
		updatingSeq = updatingSeq + 1
		if not updatingOn then
			return
		end
		updatingOn = false
		if N and N.refresh and N.refresh.IsRunning() then
			N.EmitRefreshProgress()
			return
		end
		local frame = Agio.UI and Agio.UI.AHFrame
		if frame and type(frame.SetLoading) == "function" then
			frame.SetLoading(false)
		end
	end
	local function ShowUpdating()
		updatingSeq = updatingSeq + 1
		local mine = updatingSeq
		local frame = Agio.UI and Agio.UI.AHFrame
		if not (frame and type(frame.SetLoading) == "function") then
			return
		end
		updatingOn = true
		frame.SetLoading(true, Text("updating_offers"))
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(4.0, function()
				if mine == updatingSeq then
					ClearUpdating()
				end
			end)
		end
	end

	-- `trigger` names what asked for the search: "r" and "select" (a player) or "auto", "post", "bag", "reload" (automatic).
	local function ParkSearch(itemKey, trigger, reason)
		sellParked = true
		Agio.AH.Gate.ParkUser("search", reason, function()
			return Agio.AH.Query.SearchItem(itemKey)
		end, {
			automatic = AUTOMATIC_SEARCH[trigger] == true,
			itemKey = itemKey,
			onSent = function(info)
				sellParked = false
				if (info.collapsed or 0) > 0 then
					Agio.Log("info", "ah.sell", "search.collapsed", "Parked item search sent on readiness", {
						count = info.collapsed + 1, collapsed = info.collapsed, trigger = trigger, waitedSec = info.waitedSec,
					})
				end
				if trigger == "r" then
					Agio.Log("info", "ah.sell", "search.r.sent", "R search sent on readiness", {
						waitedSec = info.waitedSec, attempts = info.attempts,
					})
				end
			end,
			onDrop = function(dropReason, info)
				sellParked = false
				if pendingId == Agio.ItemKey.ToID(itemKey) then
					pendingId = nil
				end
				Agio.Log("info", "ah.sell", "search.dropped", "Parked item search dropped", {
					reason = dropReason, trigger = trigger, timeout = info.timeout == true, cancelled = info.cancelled == true,
					waitedSec = info.waitedSec,
				})
			end,
		})
		if trigger == "r" then
			Agio.Log("info", "ah.sell", "search.r.parked", "R search refused by the client: parked until it is ready", {
				reason = reason, attempts = 1,
			})
		end
	end

	-- Sends (or parks) the search of an item. Returns the outcome for the log: "sent", "parked" or "failed", with its reason.
	local function SendSearch(itemKey, trigger)
		if AUTOMATIC_SEARCH[trigger] and Agio.AH.Gate.HasWaitingUser() then
			-- A request waits for the client: this automatic search queues behind it, without a client call.
			ParkSearch(itemKey, trigger, Refusal.BUSY)
			return "parked", Refusal.BUSY
		end
		local sent, reason = Agio.AH.Query.SearchItem(itemKey)
		if sent ~= false then
			return "sent"
		end
		if reason ~= Refusal.THROTTLED and reason ~= Refusal.BUSY then
			Agio.Log("warn", "ah.sell", "search.failed", "Item search could not be sent", {
				reason = reason or Refusal.CALL_FAILED, trigger = trigger,
			})
			return "failed", reason or Refusal.CALL_FAILED
		end
		ParkSearch(itemKey, trigger, reason)
		return "parked", reason
	end

	-- The listing of the selected item after one selection. `cause` is what picked it: "select" (a click on its row, always
	-- searched), "auto" (the first row, nothing was selected yet), "bag" (the selected item left the bags), "post" (the
	-- selection after a posting) or "show" (the tab is shown again): a shown item that was never answered is searched as
	-- "auto", an answered one keeps its listing. A selection while the tab is hidden sends nothing; the first show of the tab
	-- searches it. Returns "sent", "parked" or "skipped" with the reason (the log of sell.select).
	local function RequestListing(item, cause)
		if not item.itemKey then
			return "skipped", "no_item_key"
		end
		local id = Agio.ItemKey.ToID(item.itemKey)
		if cause == "show" then
			if id == answeredId then
				return "skipped", "listed"
			end
			if id == pendingId then
				return "skipped", "pending"
			end
			cause = "auto"
		end
		if not root:IsShown() then
			return "skipped", "hidden"
		end
		local outcome, reason = SendSearch(item.itemKey, cause)
		if outcome == "sent" or outcome == "parked" then
			pendingId = id
		end
		return outcome, reason
	end

	-- Runs only when a purchase completed (onDone is never called for a failed or cancelled buy).
	-- The blue selection paint is reset; the Flip Radar marker is kept. The competition list is reloaded by the
	-- AH_PURCHASE_SUCCEEDED event (purchaseReload below), not here.
	local function AfterSellPurchase()
		compSelection = nil
	end

	-- A confirmed purchase reloads the item selected here once (AH_PURCHASE_SUCCEEDED), through the same search path as
	-- a selection. The Sell tab's competition list buys only the item selected here, so the purchases it makes reload it;
	-- a Buy-tab purchase of that same item reloads it too when it completes while this tab is on screen.
	local purchaseReload = Agio.AH.Buy.NewPurchaseReloader("sell", function(itemID)
		if not root:IsShown() or not Agio.AH.Gate.IsAHOpen() then
			return false
		end
		if not selectedItem or not selectedItem.itemKey or Agio.ItemKey.ToID(selectedItem.itemKey) ~= itemID then
			return false
		end
		SendSearch(selectedItem.itemKey, "reload")
		return true
	end)

	-- The competition table is one card (the prototype's table panel): the card's border, the header band on top, the rows
	-- below it, inset 1 px. The card is placed by LayoutCompArea.
	local compCard = CreateFrame("Frame", nil, center)
	Theme.Paint(compCard, "panel")

	local colHdr = CreateFrame("Frame", nil, compCard)
	colHdr:SetHeight(COMP_HDR_H)
	colHdr:SetClipsChildren(true)
	Theme.Paint(colHdr, "table.header")

	local headerLabels = {}
	local headerHits = {} -- the hover frames of the header cells (OfferColumns.PlaceHeaderHit)

	local compBox = CreateFrame("Frame", nil, compCard)
	compBox:SetClipsChildren(true)
	compBox:EnableMouseWheel(true)

	-- Empty state: no item selected yet. The main column is one panel with the cart and the hint (the prototype's `.empty`
	-- in the `.pn`): the posting box, the competition label and table are hidden meanwhile (RenderComp shows them again).
	local emptyBox = CreateFrame("Frame", nil, center)
	emptyBox:SetAllPoints(center)
	Theme.Paint(emptyBox, "panel")
	local emptyIcon = emptyBox:CreateTexture(nil, "ARTWORK")
	emptyIcon:SetSize(28, 28)
	Agio.Theme.Icons.Apply(emptyIcon, "cart")
	emptyIcon:SetPoint("CENTER", emptyBox, "CENTER", 0, 12)
	local compEmptyLbl = Theme.CreateText(emptyBox, "dim", 12)
	compEmptyLbl:SetPoint("TOP", emptyIcon, "BOTTOM", 0, -8)
	compEmptyLbl:SetPoint("LEFT", emptyBox, "LEFT", 20, 0)
	compEmptyLbl:SetPoint("RIGHT", emptyBox, "RIGHT", -20, 0)
	compEmptyLbl:SetJustifyH("CENTER")
	compEmptyLbl:SetWordWrap(false)
	compEmptyLbl:SetText(Text("sell_pick_item"))
	emptyBox:Show()

	local bagsScrollBar = Agio.UI and Agio.UI.CreateSlimScrollBar and Agio.UI.CreateSlimScrollBar(N.bagsBox, {
		width = SCROLL_W,
		onScroll = function(offset)
			local nextOff = math.floor((offset or 0) + 0.5)
			if nextOff ~= bagScrollOffset then
				bagScrollOffset = nextOff
				if RenderBags then RenderBags() end
			end
		end,
	})
	---@cast bagsScrollBar AgioSlimScrollBar|nil
	if bagsScrollBar then
		bagsScrollBar:SetPoint("TOPRIGHT", N.bagsBox, "TOPRIGHT", 0, 0)
		bagsScrollBar:SetPoint("BOTTOMRIGHT", N.bagsBox, "BOTTOMRIGHT", 0, 0)
		bagsScrollBar:SetFrameLevel(N.bagsBox:GetFrameLevel() + 5)
	end

	local compScrollBar = Agio.UI and Agio.UI.CreateSlimScrollBar and Agio.UI.CreateSlimScrollBar(compBox, {
		width = SCROLL_W,
		onScroll = function(offset)
			local nextOff = math.floor((offset or 0) + 0.5)
			if nextOff ~= compScrollOffset then
				compScrollOffset = nextOff
				if RenderComp then RenderComp() end
			end
		end,
	})
	---@cast compScrollBar AgioSlimScrollBar|nil
	if compScrollBar then
		compScrollBar:SetPoint("TOPRIGHT", compBox, "TOPRIGHT", 0, 0)
		compScrollBar:SetPoint("BOTTOMRIGHT", compBox, "BOTTOMRIGHT", 0, 0)
		compScrollBar:SetFrameLevel(compBox:GetFrameLevel() + 5)
	end

	-- The tag of the reference shown in the market column ("typical" or "lowest"), set by the refresh.

		-- Horizontal scroll of the offer columns: the first column stays pinned, the others move inside a clipped view,
		-- in the header and in every row. The buy button of a row is pinned at the right, outside that view.
		local compHScroll = 0
		local compRowsBottom = 0
		local compHBar = nil
		local compHeaderView = CreateFrame("Frame", nil, colHdr)
		compHeaderView:SetClipsChildren(true)
		-- The header slot of the buy column has no text; it scrolls with the other header labels.
		local compBuyHead = Theme.CreateText(compHeaderView, "colhead", 10)
		local measureCompHead = Theme.CreateText(colHdr, "colhead", 10)
		measureCompHead:Hide()

		-- Width of a text on one line (the client measures it; the stub client has no measure: 0).
		local function CompTextWidth(fs)
			local w = fs.GetStringWidth and fs:GetStringWidth() or nil
			return tonumber(w) or 0
		end

		-- Natural width of one offer column: its header and the texts of the rows that are rendered.
		local function MeasureCompColumn(index, _, label)
			measureCompHead:SetWordWrap(false)
			measureCompHead:SetText(label or "")
			local maxW = CompTextWidth(measureCompHead)
			for i = 1, #compRows do
				local cell = compRows[i]._cells and compRows[i]._cells[index]
				local cellW = cell and CompTextWidth(cell) or 0
				if cellW > maxW then maxW = cellW end
			end
			return maxW
		end

		local function LayoutCompColumns()
			local totalOffers = (selectedItem and selectedItem.offers) and (hint.displayCount or #selectedItem.offers) or 0
			local hasScroll = compScrollBar and (totalOffers > visibleCompRows)
			-- The rows are as wide as the box; the scroll bar takes its right edge.
			local w = math.max(120, (compBox:GetWidth() or 460) - (hasScroll and SCROLL_W or 0))
			local buyW = Agio.UI.OfferGrid.BuyWidth(0)
			local grid = OfferColumns.ComputeGridLayout(w, MeasureCompColumn, buyW)
			local layout, plan = grid.layout, grid.plan
			GridHScroll.Report("buyOffers", plan)
			compHScroll = GridHScroll.ClampOffset(compHScroll, plan.maxOffset)
			if compHBar then
				compHBar:SetRange(grid.scrollW, plan.viewW)
				compHBar:SetOffset(compHScroll, true)
				compHBar:SetShown(not plan.fits)
			end
			-- The rows stop above the bar while the columns scroll.
			compRowsBottom = plan.fits and 0 or (GridHScroll.BAR_H + 4)
			compBox:SetPoint("BOTTOMRIGHT", -1, compRowsBottom + 1)

			compHeaderView:ClearAllPoints()
			compHeaderView:SetPoint("TOPLEFT", colHdr, "TOPLEFT", grid.viewLeft, 0)
			compHeaderView:SetPoint("BOTTOMRIGHT", colHdr, "BOTTOMRIGHT", -grid.rightPad, 0)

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
					fs = Theme.CreateText(i == 1 and colHdr or compHeaderView, "colhead", 10)
					fs:SetWordWrap(false)
					headerLabels[i] = fs
				end
				fs:ClearAllPoints()
				if i == 1 then
					fs:SetPoint("LEFT", colHdr, "LEFT", c.x, 0)
				else
					fs:SetPoint("LEFT", compHeaderView, "LEFT", GridHScroll.CellX(c.x, grid.viewLeft, compHScroll), 0)
				end
				fs:SetWidth(c.width)
				Agio.Theme.Text.SetAlign(fs, c.align)
				fs:SetText(c.label)
				fs:Show()
				OfferColumns.PlaceHeaderHit(headerHits, i, i == 1 and colHdr or compHeaderView, fs, c.key)
			end

			compBuyHead:ClearAllPoints()
			compBuyHead:SetPoint("LEFT", compHeaderView, "LEFT", GridHScroll.CellX(grid.actionX, grid.viewLeft, compHScroll), 0)
			compBuyHead:SetWidth(buyW)

			for i = 1, #compRows do
				local row = compRows[i]
				row._buy:ClearAllPoints()
				row._buy:SetPoint("LEFT", row._view, "LEFT", GridHScroll.CellX(grid.actionRightX, grid.viewLeft, compHScroll), 1)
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
						cell = Theme.CreateText(j == 1 and row or row._view, "tab", 12)
						cell:SetWordWrap(false)
						row._cells[j] = cell
					end
					cell:ClearAllPoints()
					if j == 1 then
						cell:SetPoint("LEFT", row, "LEFT", c.x, -1)
					else
						cell:SetPoint("LEFT", row._view, "LEFT", GridHScroll.CellX(c.x, grid.viewLeft, compHScroll), -1)
					end
					cell:SetWidth(c.width)
					Agio.Theme.Text.SetAlign(cell, c.align)
					cell:Show()
				end
			end
			-- The horizontal bar takes the bottom of the rows: the card keeps the head and at least two whole rows.
			local minCardH = 2 + COMP_HDR_H + compRowsBottom + COMP_MIN_ROWS * COMP_ROW_H
			if (compCard:GetHeight() or 0) < minCardH then
				compCard:SetHeight(minCardH)
			end
		end

		-- The bar under the offer rows: shown only while the columns are wider than the grid.
		compHBar = GridHScroll.CreateBar(center, {
			onScroll = function(off)
				compHScroll = off
				LayoutCompColumns()
			end,
		})
		compHBar:SetPoint("BOTTOMLEFT", center, "BOTTOMLEFT", 0, 0)
		compHBar:SetPoint("BOTTOMRIGHT", center, "BOTTOMRIGHT", 0, 0)
		if Theme.OnFontsChanged then
			Theme.OnFontsChanged(function()
				if compBox:IsShown() then LayoutCompColumns() end
			end)
		end
	compBox:SetScript("OnSizeChanged", function()
		if compLayout.areaBusy then
			return
		end
		if SyncCompBoxSize then
			Theme.Window.Resized(compBox, "sell.comp", function()
				if not compLayout.areaBusy and SyncCompBoxSize then
					SyncCompBoxSize()
				end
			end)
		end
	end)
	compBox:SetScript("OnMouseWheel", function(_, delta)
		-- Shift + wheel scrolls the competition columns horizontally, the wheel alone the offers.
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			if compHBar then compHBar:SetOffset(compHBar:GetOffset() - (delta * GridHScroll.WHEEL_STEP)) end
			return
		end
		if not selectedItem or not selectedItem.offers then return end
		local SP = Agio.MODULES.SellPlanner
		local totalOffers = hint.displayCount or #selectedItem.offers
		local hereH = Agio.UI.SellPriceHint.HereLineHeight()
		local maxOff = SP.CompMaxScroll(totalOffers, hint.hereAt, compBox:GetHeight() or 280, COMP_ROW_H, hereH)
		local nextOff = math.max(0, math.min(maxOff, compScrollOffset - delta))
		if nextOff ~= compScrollOffset then
			compScrollOffset = nextOff
			if RenderComp then RenderComp() end
		end
	end)

	local function CurrentUnitPrice()
		return priceInput:GetCopper()
	end

	local function SetUnitPrice(copper)
		priceInput:SetCopper(copper)
	end

	-- The client's deposit for `qty` units of a bag row at the duration on screen, and whether the client told it. The row's own
	-- location is used (a commodity needs none), so the placeholder of Post.CalculateDeposit only applies when it cannot tell.
	function N.PostingDeposit(item, qty)
		local loc = nil
		if item.bag and item.slot then
			loc = Agio.AH.Api.ItemLocationFromBagSlot(item.bag, item.slot)
		end
		return Agio.AH.Post.CalculateDeposit(loc, item.isCommodity == true, item.id, DURATIONS[durIndex], qty)
	end

	-- The unit price a posting of this row really carries: a commodity's is whole silver when the client takes no copper, as the
	-- posting service rounds it.
	function N.PostedPrice(item, unit)
		if item.isCommodity == true and not Agio.AH.Api.SupportsCopperValues() then
			return Agio.AH.Post.RoundCommodityPrice(unit)
		end
		return unit
	end

	-- What `qty` units of a bag row leave after the fee at the price they are really posted at, and the fee (0 with no price).
	function N.PostingNet(item, unit, qty)
		if unit <= 0 then
			return 0, 0
		end
		return Agio.Money.PostingNet(N.PostedPrice(item, unit), qty)
	end

	-- Selling `qty` units of `item` to an NPC pays more than listing them on the auction house at `unit`? (the rule lives in
	-- the core: it takes the auction cut and the deposit off; a deposit the client does not tell counts as nothing). The
	-- posting warning and the Sell list's NPC marks both use it.
	local function VendorBeatsAuctionFor(item, qty, unit)
		local PE = Agio.PriceEngine
		if not (item and PE and PE.VendorVsAuction) then
			return nil
		end
		local deposit, known = N.PostingDeposit(item, qty)
		if unit and unit > 0 then
			unit = N.PostedPrice(item, unit)
		end
		local cmp = PE.VendorVsAuction(item.key or ("i:" .. tostring(item.id)), unit, qty, known and deposit or nil)
		if cmp and cmp.vendorWins then
			return cmp
		end
		return nil
	end

	local function VendorBeatsAuction(qty, unit)
		return VendorBeatsAuctionFor(selectedItem, qty, unit)
	end

	-- Marks every item of the sell list that the NPC pays more for: the same rule as the posting warning, at the unit price
	-- MarkUnitPrice gives and the units its default posting carries. It reads prices the addon already has (no auction house
	-- request per row); an item without a known price is not marked.
	-- The marks last logged: RenderBags runs several times for one list build (a selection redraws the list), so the debug
	-- line is written once per list build, that is when the marked set or the list size changed.
	local lastNpcMarkLog = nil
	local function MarkNpcItems(list)
		local keys = {}
		for i = 1, #list do
			local it = list[i]
			local cmp = VendorBeatsAuctionFor(it, Agio.MODULES.SellPlanner.PostDefaultQty(it), MarkUnitPrice(it))
			it.npcPaysMore = cmp ~= nil
			if cmp then
				keys[#keys + 1] = tostring(it.key or it.id)
			end
		end
		local signature = table.concat(keys, ",") .. "/" .. tostring(#list)
		if #list > 0 and signature ~= lastNpcMarkLog then
			lastNpcMarkLog = signature
			Agio.Log("debug", "ah.sell", "sell.npc_marked", "The sell list marks the items the NPC pays more for", {
				marked = #keys, total = #list,
			})
		end
	end

	-- Units of one posting: the typed quantity, bounded by Agio.MODULES.SellPlanner.ClampPostQty (a non-stackable
	-- item is always one piece; the bag, the posting cap and an item's slot stack bound the rest).
	local function PostQty()
		if not selectedItem then
			return 1
		end
		return Agio.MODULES.SellPlanner.ClampPostQty(selectedItem, qtyBox:GetValue())
	end

	-- The most one posting of the selected item carries (the same bound PostQty clamps to): the N of the quantity reason.
	local function PostQtyLimit()
		return selectedItem and Agio.MODULES.SellPlanner.PostDefaultQty(selectedItem) or 1
	end

	-- Whether the quantity box reads a quantity: a whole number from 1 to PostQtyLimit, as the player sees it in the box. A blank
	-- or zero box is not one: PostQty would post 1 while the box shows nothing (the posting is then refused, see PostBlockReason).
	local function TypedQtyReads()
		local digits = (qtyBox.editBox:GetText() or ""):gsub("[%s%.]", "")
		local n = digits:match("^%d+$") and tonumber(digits) or nil
		return n ~= nil and n >= 1 and n <= PostQtyLimit()
	end

	-- The quantity field holds at most what one posting of the selected item carries (the bag, the posting cap and an item
	-- auction's slot: the Max button's value). It follows every change of item, bags and posting: each selection, each
	-- bag refresh and each UpdateNetLine call it, before the value is set. Without a selected item the field holds 1.
	local function SyncPostQtyMax()
		qtyBox:SetMax(selectedItem and Agio.MODULES.SellPlanner.PostDefaultQty(selectedItem) or 1)
		local digits = QtyMaxDigits()
		if digits ~= lastQtyDigits then
			lastQtyDigits = digits
			if LayoutCompArea then
				LayoutCompArea(flipBar ~= nil and flipBar:IsShown() == true)
			end
		end
	end

	-- Row of a bag item in the sell list, read when a posting is accepted (see AdvancePostedSelection).
	local function IndexOfBagItem(key)
		for i = 1, #bagItems do
			if bagItems[i].key == key then
				return i
			end
		end
		return nil
	end

	local function NowSeconds()
		return (type(_G.GetTime) == "function" and _G.GetTime()) or nil
	end

	-- Publicar's state. PaintPostButton is the only writer of its label and of its enabled state, so every path (a posting,
	-- its settling, the NPC-pays-more warning, the confirmation, a selection change) follows the same rule:
	--   the client holds the posting (awaitingConfirm): the label is Confirmar and the button is enabled for that click only;
	--   a posting in flight (pendingPost): the button is disabled, and a press posts nothing;
	--   settled: the label is Publicar, disabled until the client can take another request (WaitPostReady), then enabled.
	-- The NPC-pays-more warning (npcWarn) reads Confirmar and is enabled. Each paint also repaints the button through the
	-- skin: its active look reads the enabled state, so a disabled Publicar gets the skin's disabled look.
	-- A confirmed posting may still sit inside the client's message throttle, and a press then is refused at once: the
	-- wait polls the client and enables the button when it can take a request. After POST_READY_POLLS checks the button
	-- comes back anyway, so a press reports the refusal as it always did. The poll only enables the button (it posts nothing).
	local POST_READY_POLL_SECONDS = 0.25
	local POST_READY_POLLS = 32
	local postReadyWaiting = false
	local postReadyToken = 0
	-- The NPC-pays-more warning: the first click on Publicar posts nothing, shows the warning as a toast and arms the button,
	-- whose label becomes "Confirmar". The second physical click on the armed button posts (PostNow inside that OnClick).
	-- `npcWarn` remembers what was armed: item key, units, unit price and duration. A change of any of them disarms it.
	local npcWarn = nil

	local function ClientReadyForPost()
		return Agio.AH.Gate.IsReadyToSend() and not Agio.AH.Gate.IsBusy()
	end

	-- The reason Publicar is disabled now, or nil when it is enabled: the posting in flight, the price or the quantity not
	-- set (with an item selected), or the client not ready yet. A held or armed posting (Confirmar) is always enabled. Its
	-- tooltip shows this reason. The price is read first, as the prototype does.
	local function PostBlockReason()
		local held = pendingPost ~= nil and pendingPost.awaitingConfirm == true
		local inFlight = pendingPost ~= nil and not held
		local armed = npcWarn ~= nil and not inFlight
		if inFlight then
			return Text("sell_post_busy")
		end
		if held or armed then
			return nil
		end
		if selectedItem then
			if CurrentUnitPrice() <= 0 then
				return Text("sell_post_no_price")
			end
			if not TypedQtyReads() then
				return string.format(Text("sell_post_bad_qty"), PostQtyLimit())
			end
		end
		if postReadyWaiting then
			return Text("sell_post_client_wait")
		end
		return nil
	end

	-- Whether a click on Publicar is awaited now: the client holds the posting (Confirmar), or the NPC warning is armed.
	-- The label, the icon and the tooltip read it alike, so they never disagree.
	N.PostAwaitingClick = function()
		local held = pendingPost ~= nil and pendingPost.awaitingConfirm == true
		local armed = npcWarn ~= nil and not (pendingPost ~= nil and not held)
		return held or armed
	end
	-- The icon of Publicar: the send icon with its label, and with the label hidden (the icon alone) the check icon while
	-- a click is awaited (Confirmar), so the second click is never taken for the first. SetIcon refits the button, so it is
	-- only called when the name changes; the pinned width stays.
	N.SyncPostIcon = function()
		local name = (postBtn._labelHidden == true and N.PostAwaitingClick()) and "check" or "send"
		if postBtn._iconName ~= name then
			postBtn:SetIcon(name)
		end
	end

	local function PaintPostButton()
		postBtn._label:SetText(Text(N.PostAwaitingClick() and "sell_post_confirm" or "sell_post"))
		N.SyncPostIcon()
		postBtn:Fit()
		local enabled = PostBlockReason() == nil
		if enabled then
			if postBtn.Enable then
				postBtn:Enable()
			elseif postBtn.SetEnabled then
				postBtn:SetEnabled(true)
			end
		elseif postBtn.Disable then
			postBtn:Disable()
		elseif postBtn.SetEnabled then
			postBtn:SetEnabled(false)
		end
		Theme.SetButtonActive(postBtn, true)
		-- An open reason tooltip of Publicar follows the new state.
		Agio.UI.SellPriceHint.RefreshReason()
	end
	-- Publicar's tooltip: the reason it is disabled, shown only while it is. With the label hidden (the icon alone) it
	-- first names the action (Publicar, or Confirmar while a click is awaited).
	Agio.UI.SellPriceHint.BindReason(postBtn, PostBlockReason, function()
		if postBtn._labelHidden ~= true then
			return nil
		end
		return Text(N.PostAwaitingClick() and "sell_post_confirm" or "sell_post")
	end)

	local function WaitPostReady(token, polls)
		if token ~= postReadyToken or pendingPost then
			return
		end
		local timer = _G.C_Timer
		if polls >= POST_READY_POLLS or ClientReadyForPost() or not (timer and timer.After) then
			postReadyWaiting = false
			PaintPostButton()
			return
		end
		timer.After(POST_READY_POLL_SECONDS, function()
			WaitPostReady(token, polls + 1)
		end)
	end

	-- A settled posting: Publicar waits for the client, then comes back (WaitPostReady). Nothing is posted here.
	local function ReleasePostButton()
		postReadyToken = postReadyToken + 1
		postReadyWaiting = true
		PaintPostButton()
		WaitPostReady(postReadyToken, 0)
	end

	-- Ends the armed state: the label goes back to Publicar and nothing is posted. A no-op when nothing is armed.
	local function DisarmNpcWarn(reason)
		local armed = npcWarn
		if not armed then
			return
		end
		npcWarn = nil
		PaintPostButton()
		Agio.Log("info", "ah.sell", "post.npc_warn.disarmed", "NPC-pays-more warning disarmed", {
			reason = reason, key = armed.key,
		})
	end

	local function NotifySell(message, kind)
		Agio.Kit.Notify(message, kind)
	end

	-- A refused or failed posting is shown to the player as a toast (Kit.ShowRefusal, severity by key). Nothing is retried.
	local function ShowSellRefusal(key, arg)
		if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
			Agio.Kit.ShowRefusal(key, arg)
		end
	end

	-- A click is refused while a posting is in flight or the bridge is busy with another request.
	local function PostInFlight()
		if not pendingPost and not (Agio.AH.Gate.IsBusy()) then
			return false
		end
		Agio.Log("info", "ah.sell", "post.busy", "Posting refused: a request is still in flight", {
			pending = pendingPost ~= nil,
		})
		ShowSellRefusal(Agio.Enums.PurchaseRefusal.BUSY, Agio.AH.Gate.GetBusyKind())
		return true
	end

	-- Ends the posting in flight and re-enables Publicar. Only "confirmed" (AUCTION_HOUSE_AUCTION_CREATED) may advance
	-- the selection, and only through the record's `advance` flag: a safety timeout, a game error, the closing of the
	-- Auction House or a failed call leave the selection where it is. Reasons: "confirmed"; "post_error" (the client refused
	-- the posting: its toast came from the Post service, or the game error of the posting); "safety_timeout" (nothing answered
	-- within POST_SAFETY_TIMEOUT_SEC: a warn and a toast, the posting may still have gone through); "closed", "cancelled",
	-- "confirm_failed", "no_posting". A posting waiting for its confirmation is not in flight: DropHeldPost ends it.
	local function SettlePendingPost(reason)
		local posted = pendingPost
		if not posted then
			return nil
		end
		pendingPost = nil
		local now = NowSeconds()
		Agio.Log((reason == "confirmed" or reason == "cancelled") and "info" or "warn", "ah.sell", "post.settled", "Posting in flight settled", {
			reason = reason,
			key = posted.key,
			advance = posted.advance == true,
			duration = (now and posted.at and (now - posted.at)) or nil,
		})
		if reason == "safety_timeout" then
			ShowSellRefusal("post_unconfirmed", posted.name or "")
		end
		ReleasePostButton()
		return posted
	end

	-- The long safety timeout of a posting in flight: when nothing answered it within POST_SAFETY_TIMEOUT_SEC, Publicar comes
	-- back (SettlePendingPost "safety_timeout"). It acts only on the posting it was armed for: a posting settled since, or the
	-- next part of a stack, is not touched by it.
	local function ArmPostSafetyTimeout(posted)
		local timer = _G.C_Timer
		if not (timer and type(timer.After) == "function") then
			return
		end
		timer.After(POST_SAFETY_TIMEOUT_SEC, function()
			if pendingPost == posted and not posted.awaitingConfirm then
				SettlePendingPost("safety_timeout")
			end
		end)
	end

	-- Drops the posting the client holds for the player's confirmation: nothing is posted and nothing is recorded. The Post
	-- service emits AH_POST_CANCELLED, which settles this view's copy too (SettlePendingPost is a no-op once it has settled).
	local function DropHeldPost(reason)
		local held = pendingPost
		if not (held and held.awaitingConfirm) then
			return false
		end
		Agio.AH.Post.Dismiss()
		SettlePendingPost("cancelled")
		Agio.Log("info", "ah.sell", "post.confirm.dropped", "Posting waiting for its confirmation dropped: nothing was posted", {
			reason = reason, key = held.key, qty = held.qty,
		})
		return true
	end

	-- The view hides (tab, window or Auction House): the armed warning, a posting waiting for its confirmation and a bag
	-- price refresh are dropped.
	root:HookScript("OnHide", function()
		DisarmNpcWarn("hidden")
		DropHeldPost("hidden")
		pendingId = nil
		if N and N.refresh and N.refresh.IsRunning() then
			N.refresh.Stop("view_hidden")
		end
		ClearUpdating()
	end)

	-- Confirmar on Publicar: the hardware click the client's Confirm call needs. The posting the client holds is sent as it
	-- was held (Post.Confirm); the server's AUCTION_HOUSE_AUCTION_CREATED then settles it as any posting. The button is
	-- disabled from this click on, so a second press cannot confirm the same posting.
	local function ConfirmHeldPost(held)
		local posting = Agio.AH.Post.GetPending()
		if not posting then
			Agio.Log("warn", "ah.sell", "post.confirm_none", "Confirmation asked with no posting waiting", { key = held.key })
			SettlePendingPost("no_posting")
			return
		end
		held.awaitingConfirm = false
		held.at = NowSeconds()
		PaintPostButton()
		local ok, reason = Agio.AH.Post.Confirm()
		if ok then
			Agio.Log("info", "ah.sell", "post.confirm.sent", "Confirmation of the posting sent: waiting for the server", {
				key = held.key, qty = posting.qty, unitPrice = posting.unitPrice,
			})
			ArmPostSafetyTimeout(held)
			NotifySell(Agio.Strings.T("ah", "sell_post_started", posting.name or "", tostring(posting.qty or 0),
				Agio.Money.Format(posting.unitPrice or 0)), "success")
			return
		end
		if reason == Agio.Enums.PurchaseRefusal.BUSY or reason == Agio.Enums.PurchaseRefusal.THROTTLED then
			-- The gate refused the confirmation for now: the posting keeps waiting and Confirmar stays enabled.
			held.awaitingConfirm = true
			PaintPostButton()
			Agio.Log("info", "ah.sell", "post.confirm_busy", "The confirmation was refused for now: the posting keeps waiting", {
				reason = reason, key = held.key,
			})
			ShowSellRefusal(reason, reason == Agio.Enums.PurchaseRefusal.BUSY and Agio.AH.Gate.GetBusyKind() or posting.name or "")
			return
		end
		if reason == Agio.Enums.PostRefusal.SLOT_CHANGED or reason == Agio.Enums.PostRefusal.POST_FEWER_UNITS then
			-- The bag slot changed: the Post service dropped the posting, shows its toast and emits AH_POST_CANCELLED (which settles
			-- this view). Nothing else to show.
			return
		end
		Agio.Log("warn", "ah.sell", "post.confirm_refused", "The confirmed posting was not accepted", { reason = reason, key = held.key })
		SettlePendingPost("confirm_failed")
		ShowSellRefusal("post_rejected", posting.name or "")
	end

	-- Every selection opens the box on the maximum one posting can carry (the whole bag, capped by the
	-- posting limit and, for item auctions, by the slot). Earlier typed values are not remembered.
	local function ApplyPostQty(it)
		SyncPostQtyMax()
		qtyBox:SetValue(Agio.MODULES.SellPlanner.PostDefaultQty(it))
	end

	-- The post quantity controls follow the item: non-stackable items post one piece, so the
	-- The Max shortcut is not offered and the field stays at 1 (quick sell keeps working as always).
	local function SyncPostQtyControls()
		SyncPostQtyMax()
		local unique = (selectedItem ~= nil) and Agio.MODULES.BuyValidation.IsNonStackable(selectedItem)
		if unique then
			qtyBox:SetValue(1)
			qtyBox:SetEnabled(false)
			maxBtn:Hide()
		else
			qtyBox:SetEnabled(true)
			maxBtn:Show()
		end
	end

	-- A typed value over what one posting can carry is rewritten to the value that will be posted, so
	-- the box always shows the quantity the click sends. The rewrite fires OnTextChanged, which comes
	-- back here, but the box then already holds the clamped value and nothing changes (no loop).
	local function SnapPostQtyBox()
		if not selectedItem or Agio.MODULES.BuyValidation.IsNonStackable(selectedItem) then
			return
		end
		local posted = PostQty()
		if qtyBox:GetValue() > posted then
			qtyBox:SetValue(posted)
		end
	end

	UpdateNetLine = function()
		SyncPostQtyMax()
		if not selectedItem then
			DisarmNpcWarn("selection")
			DropHeldPost("selection")
			netLine:SetText(Text("sell_pick_item"))
			if postBtn then
				PaintPostButton()
			end
			return
		end
		SnapPostQtyBox()
		local qty = PostQty()
		local unit = CurrentUnitPrice()
		local net, cut = N.PostingNet(selectedItem, unit, qty)
		local dur = DURATIONS[durIndex]
		local typedOk = TypedQtyReads()
		-- A changed selection, quantity, price or duration disarms an armed NPC-pays-more warning: the next Publicar
		-- is a first click again. A quantity the box does not read (blank or zero) disarms it too.
		if npcWarn then
			local reason = nil
			if npcWarn.key ~= selectedItem.key then
				reason = "selection"
			elseif not typedOk then
				reason = "quantity_unset"
			elseif npcWarn.qty ~= qty then
				reason = "quantity"
			elseif npcWarn.unit ~= unit then
				reason = "price"
			elseif npcWarn.duration ~= dur then
				reason = "duration"
			end
			if reason then
				DisarmNpcWarn(reason)
			end
		end
		-- The client holds the posting with the item, units, price and duration it was asked with: a change of any of them
		-- drops it, so Confirmar never sends something other than what the window shows.
		local held = pendingPost
		if held and held.awaitingConfirm then
			local reason = nil
			if held.key ~= selectedItem.key then
				reason = "selection"
			elseif not typedOk then
				reason = "quantity_unset"
			elseif held.qty ~= qty then
				reason = "quantity"
			elseif held.unitPrice ~= unit then
				reason = "price"
			elseif held.duration ~= dur then
				reason = "duration"
			end
			if reason then
				DropHeldPost(reason)
			end
		end
		local deposit, depositKnown = N.PostingDeposit(selectedItem, qty)
		-- The prototype's `.sl-net`: muted labels, the values muted too, and the commission in
		-- the bad colour (a negative money).
		local function Label(key)
			return Hex(Theme.Token("muted")) .. Text(key) .. "|r "
		end
		local function Value(copper, token)
			return Hex(Theme.Token(token)) .. copper .. "|r"
		end
		-- The items are spaced as the prototype's .sl-net (a 16 px gap), and the amounts are the prototype's money() (no copper
		-- once gold is shown): "Depósito 10g 50s   Comisión -10g 50s   Neto 199g 50s".
		local text = Label("sell_net_deposit") .. Value(depositKnown and Agio.Money.FormatCompact(deposit) or "—", "muted")
			.. NET_GAP .. Label("sell_net_fee") .. Value("-" .. Agio.Money.FormatCompact(cut), "bad")
			.. NET_GAP .. Label("sell_net_net") .. Value(Agio.Money.FormatCompact(net), "muted")
		local better = VendorBeatsAuction(qty, unit)
		if better then
			text = text .. NET_GAP .. string.format(Text("sell_npc_gain"), Agio.Money.FormatCompact(better.gain))
		end
		netLine:SetText(text)
		-- The price line of the competition list follows the price box, also while the player types it.
		if RenderComp then
			RenderComp()
		end
		if RefreshPostingStrip then
			RefreshPostingStrip()
		end
		-- Publicar follows the price, the quantity and the selection at once: its disabled reason (PostBlockReason) and its
		-- tooltip. PaintPostButton also refreshes an open reason tooltip.
		if postBtn then
			PaintPostButton()
		end
		Agio.UI.SellPriceHint.RefreshReason()
	end

	-- Keeps the visible row count and the columns in step when the competition box changes size. A height change that
	-- leaves the visible row count alone redraws nothing; a width change or a different number of visible rows redraws
	-- the rows once.
	SyncCompBoxSize = function()
		local w = compBox:GetWidth() or 0
		local h = compBox:GetHeight() or 0
		local widthChanged = math.abs(w - compLayout.boxW) > 0.5
		local heightChanged = math.abs(h - compLayout.boxH) > 0.5
		if not widthChanged and not heightChanged then
			return
		end
		compLayout.boxW, compLayout.boxH = w, h
		-- The thin "Tu precio" slot makes the count of whole rows depend on more than h / row height (#264): a change of
		-- it, or of the last scroll position, redraws.
		local SP = Agio.MODULES.SellPlanner
		local total, hereH = hint.displayCount or 0, Agio.UI.SellPriceHint.HereLineHeight()
		local nextVis = SP.CompVisibleCount(total, hint.hereAt, compScrollOffset, h, COMP_ROW_H, hereH)
		local nextMax = SP.CompMaxScroll(total, hint.hereAt, h, COMP_ROW_H, hereH)
		local visChanged = nextVis ~= visibleCompRows or nextMax ~= (compLayout.maxOff or 0)
		if compLayout.renderBusy or compLayout.boxBusy then
			return
		end
		if widthChanged or visChanged then
			if RenderComp then
				compLayout.Guarded("boxBusy", RenderComp)
			elseif widthChanged then
				compLayout.Guarded("boxBusy", LayoutCompColumns)
			end
		end
	end

	-- The strip is the posting card's last line: with the strip shown the card grows by STRIP_SHIFT, and the label and the
	-- table card move down with it (the prototype's order: posting card, competition label, table card).
	local function LayoutCompAreaNow(hasStrip)
		colHdr:ClearAllPoints()
		compBox:ClearAllPoints()
		compTop:ClearAllPoints()
		compCard:ClearAllPoints()
		flipBar:SetShown(hasStrip)
		local extra = LayoutPostBar()
		PlaceNetLine(extra)
		flipBar:ClearAllPoints()
		flipBar:SetPoint("TOPLEFT", POST_PAD_X, -(STRIP_TOP + extra))
		flipBar:SetPoint("TOPRIGHT", -POST_PAD_X, -(STRIP_TOP + extra))
		local shift = extra + (hasStrip and STRIP_SHIFT or 0)
		postBar:SetHeight(POST_H + shift)
		compTop:SetPoint("TOPLEFT", 0, -(POST_H + COMP_LABEL_GAP + shift))
		compTop:SetPoint("TOPRIGHT", 0, -(POST_H + COMP_LABEL_GAP + shift))
		local cardY = COMP_TOP + shift
		compCard:SetPoint("TOPLEFT", 0, -cardY)
		compCard:SetPoint("TOPRIGHT", 0, -cardY)
		-- The card is as tall as its offers, never shorter than the prototype's 250 px and never past the bottom of the
		-- column; it also keeps the head plus at least two whole rows. When the room is smaller than that the card keeps
		-- its usable minimum and the column clips its bottom (the card never moves up over the posting box).
		local room = (center:GetHeight() or 0) - cardY
		local SP = Agio.MODULES.SellPlanner
		local hereH = Agio.UI.SellPriceHint.HereLineHeight()
		local rowsH = selectedItem and selectedItem.offers and SP.CompTotalHeight(#selectedItem.offers, hint.hereAt, COMP_ROW_H, hereH) or 0
		local minCardH = 2 + COMP_HDR_H + compRowsBottom + COMP_MIN_ROWS * COMP_ROW_H
		local wanted = math.max(COMP_CARD_MIN_H, minCardH, 2 + COMP_HDR_H + rowsH + compRowsBottom)
		local height = wanted
		if room > 0 then
			height = math.min(room, wanted)
			if height < minCardH then
				height = minCardH
			end
		end
		compCard:SetHeight(math.max(minCardH, height))
		colHdr:SetPoint("TOPLEFT", 1, -1)
		colHdr:SetPoint("TOPRIGHT", -1, -1)
		compBox:SetPoint("TOPLEFT", 1, -(1 + COMP_HDR_H))
		compBox:SetPoint("BOTTOMRIGHT", -1, compRowsBottom + 1)
		compLayout.lastColW = center:GetWidth() or 0
		compLayout.lastColH = center:GetHeight() or 0
		compLayout.lastPostW = postBar:GetWidth() or 0
		compLayout.lastStrip = hasStrip
	end
	LayoutCompArea = function(hasStrip)
		if compLayout.areaBusy then
			return
		end
		compLayout.Guarded("areaBusy", LayoutCompAreaNow, hasStrip)
		SyncCompBoxSize()
	end

	-- A resize of the column or of the posting box lays the competition area out again when a dimension really changed
	-- (more than 0.5 px); repeated reports of the same size do nothing.
	RelayoutColumn = function()
		if compLayout.areaBusy or compLayout.columnBusy then
			return
		end
		local w = center:GetWidth() or 0
		local h = center:GetHeight() or 0
		local pw = postBar:GetWidth() or 0
		local strip = flipBar ~= nil and flipBar:IsShown() == true
		local lastW, lastH, lastPW, lastStrip = compLayout.lastColW, compLayout.lastColH, compLayout.lastPostW, compLayout.lastStrip
		if lastW ~= nil then
			local widthChanged = math.abs(w - lastW) > 0.5 or math.abs(pw - lastPW) > 0.5
			local heightChanged = math.abs(h - lastH) > 0.5
			local stripChanged = strip ~= lastStrip
			if not (widthChanged or heightChanged or stripChanged) then
				return
			end
		end
		compLayout.Guarded("columnBusy", LayoutCompArea, strip)
	end

	-- The posting's quote in the strip ("N uds | cotización X", the prototype's `.sl-adv`): shown while the posting is valid
	-- and no advisor (Flip Radar, a clicked offer) holds the strip.
	RefreshPostingStrip = function()
		if advisorActive or not selectedItem then
			return
		end
		local qty = PostQty()
		local unit = CurrentUnitPrice()
		-- The quote is the posting's: no quote while the price is 0 or the quantity box does not read a quantity (the prototype's
		-- `.sl-adv` shows only for a valid posting).
		if qty < 1 or unit <= 0 or not TypedQtyReads() then
			LayoutCompArea(false)
			return
		end
		-- The prototype's `.sl-adv`: a good-tinted fill (12 %) with a good rule (30 %), the text in the good colour.
		local good = Theme.Token("good")
		PaintFlipStrip({ good[1], good[2], good[3], 0.12 }, { good[1], good[2], good[3], 0.30 })
		flipSummary:SetText(Agio.Strings.T("ah", "sell_summary_quote", qty, Agio.Money.FormatCompact((N.PostingNet(selectedItem, unit, qty)))))
		LayoutCompArea(true)
	end

	-- The empty state (no item selected) is the cart panel alone; a selected item shows the posting box and the table.
	local function ShowEmptyState(isEmpty)
		emptyBox:SetShown(isEmpty)
		compEmptyLbl:SetShown(isEmpty)
		emptyIcon:SetShown(isEmpty)
		postBar:SetShown(not isEmpty)
		compTop:SetShown(not isEmpty)
		compCard:SetShown(not isEmpty)
		colHdr:SetShown(not isEmpty)
		compBox:SetShown(not isEmpty)
		flipBar:SetShown(false)
		if isEmpty then
			compHBar:Hide()
		end
	end

	-- The window opens with nothing selected: the empty state and the table's place are set before any draw.
	ShowEmptyState(true)
	LayoutCompArea(false)

	local function RenderCompNow()
		for i = 1, #compRows do
			compRows[i]:Hide()
		end
		if not selectedItem then
			advisorActive = false
			hint.displayCount, hint.hereAt = 0, nil
			if hint.hereLine then hint.hereLine:Hide() end
			ShowEmptyState(true)
			LayoutCompArea(false)
			return
		end
		ShowEmptyState(false)
		compLayout.textSize = Theme.Text.FontOffset()
		if selectedItem.offers == nil then
			selectedItem.offers, selectedItem.offersAwaited = {}, true
		end
		-- The player's price line is one more row of the list: where it lands follows the price box, and the rows
		-- the list draws (offers and the line) are counted here, before the layout reads them.
		local SP = Agio.MODULES.SellPlanner
		hint.hereAt = SP.ShowsHereLine(nil) and SP.HereIndex(selectedItem.offers, CurrentUnitPrice()) or nil
		hint.displayCount = #selectedItem.offers + (hint.hereAt and 1 or 0)
		FlipRadar.SyncItem(radar, selectedItem.id)
		local eval = FlipRadar.Evaluate(radar, selectedItem.offers)
		advisorActive = (eval ~= nil) or (compSelection ~= nil)
		if eval then
			LayoutCompArea(true)
			-- Same compact advisor as the Buy tab: green units, stacks, spend and net profit, plus the
			-- wallet-share warning when the batch costs more than 25 % of the player's money. The whole
			-- bar turns red with the warning, so it is visible without reading the line.
			local summary = Agio.Strings.T("ah", "sell_summary_flip",
				eval.units,
				#(eval.offers or {}),
				Agio.Money.FormatCompact(eval.cost or 0),
				Agio.Money.FormatCompact(eval.profit or 0)
			)
			local Lot = Agio.MODULES.BuyLot
			local money = (Agio.Money and type(Agio.Money.PlayerCopper) == "function") and Agio.Money.PlayerCopper() or 0
			local warn = Lot.ExceedsWalletShare(eval.cost or 0, money) == true
			if warn then
				summary = summary .. Lot.WalletWarningText()
			end
			local bg, edge = Agio.UI.OfferGrid.AdvisorBarColors(warn)
			PaintFlipStrip(bg, edge)
			flipSummary:SetText(summary)
		elseif compSelection then
			LayoutCompArea(true)
			local qty = compSelection.qty or 1
			local cost = compSelection.price or ((compSelection.unitPrice or 0) * qty)
			local Lot = Agio.MODULES.BuyLot
			local money = (Agio.Money and type(Agio.Money.PlayerCopper) == "function") and Agio.Money.PlayerCopper() or 0
			-- The price over the player's limit first, else the wallet share, as the purchase checks them.
			local warning = Agio.MODULES.BuyCoordinator.PriceWarning(selectedItem, radar, qty, cost)
				or (Lot.ExceedsWalletShare(cost, money) and Lot.WalletWarningText()) or nil
			local summary = Agio.Strings.T("ah", "sell_summary_quote", qty, Agio.Money.FormatCompact(cost)) .. (warning or "")
			local bg, edge = Agio.UI.OfferGrid.AdvisorBarColors(warning ~= nil)
			PaintFlipStrip(bg, edge)
			flipSummary:SetText(summary)
		else
			-- No advisor: the posting's quote takes the strip when the posting is valid.
			RefreshPostingStrip()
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
		local offers = selectedItem.offers
		local totalOffers = hint.displayCount
		local hereAt = hint.hereAt
		local itemVariant = Agio.AH.Query.VariantOf(selectedItem.itemKey)
		local farBelowMedian = SP.FarBelowMedian(offers, itemVariant)
		local stepPrice, stepped = nil, false
		if farBelowMedian then
			stepPrice, stepped = SP.SteppedPrice(offers, itemVariant)
		end
		local warnTitle = farBelowMedian and Text("price_far_below_title") or nil
		local warnBody = nil
		if farBelowMedian then
			if stepped and stepPrice then
				warnBody = userEditedPrice
					and Text("price_far_below_sell_kept")
					or string.format(Text("price_far_below_sell"), Agio.Money.FormatCompact(stepPrice))
			else
				warnBody = Text("price_far_below_buy")
			end
		end

		COMP_ROW_H = Theme.Num("rowh") or 30
		local hereH = Agio.UI.SellPriceHint.HereLineHeight()
		local boxH = compBox:GetHeight() or 280
		local maxCompOff = SP.CompMaxScroll(totalOffers, hereAt, boxH, COMP_ROW_H, hereH)
		if compScrollOffset > maxCompOff then compScrollOffset = maxCompOff end
		if compScrollOffset < 0 then compScrollOffset = 0 end
		visibleCompRows = SP.CompVisibleCount(totalOffers, hereAt, compScrollOffset, boxH, COMP_ROW_H, hereH)
		compLayout.maxOff = maxCompOff
		if compScrollBar then
			-- The bar ends where the wheel ends: the rows of the last page, which may differ from those on screen.
			compScrollBar:SetRange(totalOffers, totalOffers - maxCompOff)
			compScrollBar:SetOffset(compScrollOffset, true)
		end
		local rightPad = (compScrollBar and maxCompOff > 0) and -SCROLL_W or 0

		local cumQty = 0
		for pre = 1, math.min(compScrollOffset, totalOffers) do
			local oi = SP.OfferRowAt(hereAt, pre)
			if oi then
				cumQty = cumQty + (tonumber(offers[oi].qty) or 1)
			end
		end

		local paint = CompPaintSet(offers)
		local profitLast = ProfitLastRow(offers, radar and radar.targetPrice or nil)
		-- Rows 1..profitLast use the target row's price after the cut.
		local targetPrice = radar and radar.targetPrice or nil
		local targetNet = targetPrice and targetPrice > 0 and FlipRadar.NetTarget(targetPrice) or 0
		local acc = Theme.Token("acc")

		local hereSlotShown = false
		local firstTop = SP.CompRowTop(hereAt, compScrollOffset + 1, COMP_ROW_H, hereH)
		for slot = 1, math.min(visibleCompRows, totalOffers - compScrollOffset) do
			local idx = slot + compScrollOffset
			local oi = SP.OfferRowAt(hereAt, idx)
			local offer = oi and offers[oi] or nil
			if oi and not offer then break end
			if offer then
				cumQty = cumQty + (tonumber(offer.qty) or 1)
			end
			local rowTop = SP.CompRowTop(hereAt, idx, COMP_ROW_H, hereH) - firstTop
			local row = compRows[slot]
			if not row then
				row = CreateFrame("Button", nil, compBox)
				---@cast row AHSellCompRow
				row:SetHeight(COMP_ROW_H)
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
				row._buy = Agio.UI.OfferGrid.CreateBuyButton(row._view, 0, 24)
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
				compRows[slot] = row
			end

			row:ClearAllPoints()
			row:SetHeight(COMP_ROW_H)
			row:SetPoint("TOPLEFT", compBox, "TOPLEFT", 0, -rowTop)
			row:SetPoint("TOPRIGHT", compBox, "TOPRIGHT", rightPad, -rowTop)

			if not offer then
				-- The player's price line takes a thin slot of its own (#264), sized to its tag height.
				row:Hide()
				Agio.UI.OfferGrid.PlacePriceWarning(row, nil, false)
				hint.hereLine = hint.hereLine or Agio.UI.SellPriceHint.CreateHereLine(compBox)
				if hint.hereLine._syncSize then
					hint.hereLine._syncSize()
				end
				Agio.UI.SellPriceHint.PlaceHereLine(hint.hereLine, compBox, rowTop, rightPad, hint.slideNext)
				hint.hereLine:Show()
				hereSlotShown = true
			else
				local flipMark = eval and eval.byOfferId[offer.id]
				local paintedRow = false
				if paint[oi] then
					Agio.Theme.Color(row._bg, "fill", SELL_COLOR_SELECT[1], SELL_COLOR_SELECT[2], SELL_COLOR_SELECT[3], 0.30)
					Agio.Theme.Color(row._bar, "line", SELL_COLOR_SELECT[1], SELL_COLOR_SELECT[2], SELL_COLOR_SELECT[3], 1)
					paintedRow = true
				end
				if flipMark and flipMark.role == "profit" then
					if not paintedRow then
						Agio.Theme.Color(row._bg, "fill", SELL_COLOR_RADAR[1], SELL_COLOR_RADAR[2], SELL_COLOR_RADAR[3], 0.18)
					end
					Agio.Theme.Color(row._bar, "line", SELL_COLOR_RADAR[1], SELL_COLOR_RADAR[2], SELL_COLOR_RADAR[3], 1)
				elseif flipMark and flipMark.role == "target" then
					if not paintedRow then
						Agio.Theme.Color(row._bg, "fill", acc[1], acc[2], acc[3], 0.22)
					end
					Agio.Theme.Color(row._bar, "line", acc[1], acc[2], acc[3], 1)
				elseif not paintedRow then
					Agio.Theme.Stripe(row._bg, idx % 2 == 0, 0.22, 0.10)
					Agio.Theme.Color(row._bar, "line", 0, 0, 0, 0)
				end

				local ctx = {
					offer = offer,
					marketPrice = marketPrice,
					histPrice = histPrice,
					vendorSell = vendorSell,
					cumQty = cumQty,
					flipMark = flipMark,
					targetPrice = radar and radar.targetPrice or nil,
				}
				local priceCell = nil
				for j = 1, #visibleCols do
					local cell = row._cells[j]
					if not cell then
						cell = Theme.CreateText(j == 1 and row or row._view, "tab", 12)
						cell:SetWordWrap(false)
						row._cells[j] = cell
					end
					cell:SetText(CompCellText(visibleCols[j].key, offer, ctx, (oi <= profitLast) and CompRowProfit(offer, targetNet) or nil))
					if visibleCols[j].key == "price" then
						priceCell = cell
					end
				end
				local unitVal = tonumber(offer.unitPrice or offer.price) or 0
				local isFarBelow = farBelowMedian ~= nil and SP.SameVariant(offer, itemVariant) and SP.IsFarBelow(unitVal, farBelowMedian)
				Agio.UI.OfferGrid.PlacePriceWarning(row, priceCell, isFarBelow, warnTitle, warnBody)

				-- Normal click copies exact price (ZERO automatic undercut) and paints the row blue;
				-- MiddleClick (green) toggles the Flip Radar target exactly like in Buy.
				row:SetScript("OnClick", function(_, btn)
					local action = Agio.UI.OfferGrid.RowClickAction(btn)
					if action == Agio.Enums.RowClickAction.RADAR then
						local unit = offer.unitPrice or offer.price
						FlipRadar.Toggle(radar, selectedItem.id, unit)
						RenderComp()
						return
					end
					compSelection = offer
					userEditedPrice = true
					hint.slideNext = true
					-- The clicked row only selects the competitor and copies its price: the FLIP target (radar.itemId and
					-- radar.targetPrice) belongs to the middle click alone. It never buys or changes the posting quantity.
					SetUnitPrice(offer.unitPrice or offer.price)
					UpdateNetLine()
					RenderComp()
				end)

				Agio.UI.OfferGrid.BindBuyButton(row._buy, Agio.MODULES.BuyValidation.OfferKey(offer))
				row._buy:SetScript("OnClick", function()
					-- Goblin Mode: the row button buys only the green, profitable part of the Flip Radar
					-- (up to the margin cut). Clicking the target row never buys it above the ceiling.
					local singleRow = Agio.MODULES.BuyValidation.IsSingleAuctionRow(selectedItem, offer)
					if Agio.Config.Get("ahGoblinMode") == true then
						local eval = FlipRadar.Evaluate(radar, selectedItem.offers or {})
						local sweep = FlipRadar.BuildSweepOffer(eval, selectedItem, nil)
						if sweep then
							sweep.isSellTab = true
							-- The row's own button shows the state of this purchase.
							sweep.stateKey = Agio.MODULES.BuyValidation.OfferKey(offer)
							local sweepQty = singleRow and 1 or sweep.qty
							executePurchase({ source = "sell_flip", item = selectedItem, offer = sweep, radar = radar, qty = sweepQty, onDone = AfterSellPurchase })
							return
						end
					end
					local units = singleRow and 1 or math.max(1, math.floor(tonumber(offer.qty) or 1))
					offer.isSellTab = true
					executePurchase({ source = "sell_flip", item = selectedItem, offer = offer, radar = radar, qty = units, onDone = AfterSellPurchase })
				end)

				row:Show()
			end
		end
		if not hereSlotShown and hint.hereLine then
			hint.hereLine:Hide()
		end
		hint.slideNext = nil
		LayoutCompColumns()
		-- The list moved or its offers changed: an open advice tooltip follows (it closes when its line left the pointer).
		Agio.UI.SellPriceHint.RefreshReason()
	end

	RenderComp = function()
		if compLayout.renderBusy then
			return
		end
		compLayout.Guarded("renderBusy", RenderCompNow)
	end

	-- The offers the house already knows of the item (the client's cached results, else this visit's last answer) paint at
	-- once, before its competition search goes out. Returns true when some were known; the log names the source.
	local function PaintKnownOffers(item)
		if not item or not item.itemKey then
			return false
		end
		local offers, isComm, source = Agio.AH.Query.KnownOffers(item.itemKey, item.isCommodity)
		Agio.Log("info", "ah.sell", "offers.known", "Offers known before the search answers", {
			source = source or "none", offers = #offers,
		})
		if not source then
			ClearUpdating()
			return false
		end
		item.offers, item.offersAwaited = offers, nil
		item.isCommodity = isComm
		-- The price box takes the cheapest known offer, as it does when the answer arrives (unless the player typed one).
		if not userEditedPrice then
			SetUnitPrice(InitialUnitPrice(item))
		end
		RenderComp()
		UpdateNetLine()
		return true
	end

	-- Every pick of a bag row runs this one path: its defaults, price, competition and listing. `cause` names what picked
	-- it: "select" (a click), "auto", "bag", "post" or "show" (see RequestListing).
	local function SelectBagItem(it, cause)
		local changed = (not selectedItem) or (not it) or (selectedItem.key ~= it.key)
		selectedItem = it
		if changed then
			compScrollOffset = 0
		end
		if not it then
			RenderBags()
			RenderComp()
			UpdateNetLine()
			if sideChart then sideChart:SetItem(nil) end
			return
		end
		userEditedPrice = false
		compSelection = nil
		-- The box opens on the item's default (the whole bag, capped; or the quantity the player already
		-- typed for it), never on a bare 1: one click on Publicar posts that quantity.
		ApplyPostQty(it)
		SyncPostQtyControls()
		-- Without live offers the box opens on the list's own price: the current AH minimum, else the reference. An item
		-- with no known price clears the box, so the previous item's price is never shown for it.
		SetUnitPrice(InitialUnitPrice(it))
		RenderBags()
		RenderComp()
		UpdateNetLine()
		if sideChart then sideChart:SetItem(selectedItem) end
		-- RenderBags may have replaced the selection with its own row for the same item: the listing follows that row.
		local picked = selectedItem
		if not picked then return end
		-- The known offers paint before the competition search goes out; the search still runs and its answer replaces them.
		local known = PaintKnownOffers(picked)
		local outcome, reason = RequestListing(picked, cause)
		if known and (outcome == "sent" or outcome == "parked") then
			ShowUpdating()
		end
		Agio.Log("info", "ah.sell", "sell.select", "Sell item selected", {
			trigger = (cause == "select") and "click" or "auto", cause = cause, itemID = picked.id,
			search = outcome, reason = reason,
		})
	end

	local function ResolveBagIcon(itemId, icon)
		-- Shared core chain: an already-known icon (validated: nil, 0 and "" are rejected) or the
		-- client lookup by itemID. Never C_Item.GetItemIcon, which needs an ItemLocation on 16001.
		local info = Agio.ItemInfo
		if info and type(info.ResolveIcon) == "function" then
			return info.ResolveIcon({ id = itemId }, icon) or info.DEFAULT_ICON or 134400
		end
		return 134400
	end

	local function EnsureBagRow(slot)
		local row = bagRows[slot]
		if row then
			return row
		end
		row = CreateFrame("Button", nil, N.bagsBox)
		---@cast row AHSellBagRow
		row:SetHeight(BAG_ROW_H)
		-- The row of the prototype's `.sl-row`: its stripe and hover (OfferGrid.PaintListRow), a selection fill and a 2 px
		-- accent bar on the left (only the selected row), the 1 px rule under it, the 24 px item icon, the name with its held
		-- count, the price and the eye button. The fill is an ARTWORK texture, so it shows over the stripe.
		Agio.UI.OfferGrid.BindListRow(row)
		row._bg = row:CreateTexture(nil, "ARTWORK")
		row._bg:SetAllPoints()
		row._bar = row:CreateTexture(nil, "ARTWORK")
		row._bar:SetWidth(2)
		row._bar:SetPoint("TOPLEFT", 0, 0)
		row._bar:SetPoint("BOTTOMLEFT", 0, 0)
		row._rule = row:CreateTexture(nil, "ARTWORK")
		row._rule:SetHeight(1)
		row._rule:SetPoint("BOTTOMLEFT", 0, 0)
		row._rule:SetPoint("BOTTOMRIGHT", 0, 0)
		Agio.Theme.Color(row._rule, "rule", 1, 1, 1, 1)
		row._icoBox = CreateFrame("Frame", nil, row)
		row._icoBox:SetSize(24, 24)
		row._icoBox:SetPoint("LEFT", 10, 0)
		row._ico = row._icoBox:CreateTexture(nil, "ARTWORK")
		row._ico:SetPoint("TOPLEFT", 1, -1)
		row._ico:SetPoint("BOTTOMRIGHT", -1, 1)
		row._ico:SetTexCoord(0.08, 0.92, 0.08, 0.92)
		Theme.PaintItemIcon(row._icoBox, nil, row._ico)
		-- The favorite ribbon at the icon's corner (Comprar's, FavoriteRibbon): a child button, so its press never starts a drag.
		Agio.UI.FavoriteRibbon.Create(row)
		row._favBtn:SetPoint("CENTER", row._icoBox, "TOPLEFT", 6, -6)
		row._favBtn:SetFrameLevel(row:GetFrameLevel() + 3)
		row._favBtn:SetScript("OnClick", function()
			-- A click on the ribbon toggles the item's favorite; the list repaints on AH_LISTS_CHANGED.
			if row._bagItem then
				Agio.UI.FavoriteRibbon.Toggle(row._bagItem)
			end
		end)
		Agio.UI.FavoriteRibbon.HookHover(row, { row._icoBox })
		row._name = Theme.CreateText(row, "body", "text")
		row._name:SetPoint("LEFT", row._icoBox, "RIGHT", 9, -1)
		-- The held count follows the name in the muted colour (the prototype's `.it`); a long name is cut before it.
		row._qty = Theme.CreateText(row, "body", "muted")
		row._qty:SetPoint("LEFT", row._name, "RIGHT", 8, 0)
		row._qty:SetWordWrap(false)
		row._name:SetJustifyH("LEFT")
		row._name:SetWordWrap(false)
		-- The reference price sits left of the eye button (the prototype's `.sl-price`); the name takes what is left.
		row._price = Theme.CreateText(row, "small", "muted")
		row._price:SetPoint("RIGHT", -43, 1)
		row._price:SetJustifyH("RIGHT")
		row._price:SetWordWrap(false)
		-- The NPC tag of an item the NPC pays more for (the prototype's .sl-tag): a red outlined pill (the theme's bad badge) between
		-- the name and the price. Only the marked rows show it (RenderBags), and its width follows its text at each draw.
		row._tagBox = CreateFrame("Frame", nil, row)
		row._tagBox:SetHeight(TAG_H)
		row._tagBox:SetPoint("RIGHT", row._price, "LEFT", -8, 0)
		Theme.Paint(row._tagBox, "badge.bad", { outline = true })
		row._tag = Theme.CreateText(row._tagBox, "badge", 10)
		row._tag:SetPoint("CENTER", row._tagBox, "CENTER", 0, 0)
		row._tag:SetJustifyH("CENTER")
		row._tag:SetWordWrap(false)
		row._tagBox:Hide()
		row._tag:Hide()
		row._name:SetPoint("RIGHT", row._price, "LEFT", -8, 0)
		row._hideBtn = Agio.Kit.CreateIgnoreButton(row, 28, Agio.Strings.T("ah", "sell_hide_tip"), nil, { iconSize = 16, restAlpha = 0.6 })
		row._hideBtn:SetPoint("RIGHT", -8, 0)
		row._restoreBtn = Agio.Kit.CreateIgnoreButton(row, 28, Text("sell_restore"), nil, { iconName = "eye", iconSize = 16, restAlpha = 0.6 })
		row._restoreBtn:SetPoint("RIGHT", -8, 0)
		row._restoreBtn:Hide()

		row._tipHit = CreateFrame("Frame", nil, row)
		row._tipHit:SetPoint("TOPLEFT", row._icoBox, "TOPLEFT", 0, 2)
		row._tipHit:SetPoint("BOTTOMRIGHT", row._name, "BOTTOMRIGHT", 0, -2)
		row._tipHit:EnableMouse(true)
		row._tipHit:SetScript("OnEnter", function(self)
			local it = row._tipItem
			if it and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
				Agio.Kit.ShowItemTooltip(self, it)
			end
		end)
		row._tipHit:SetScript("OnLeave", function()
			if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
				Agio.Kit.HideItemTooltip()
			end
		end)
		row._tipHit:SetScript("OnMouseUp", function(_, btn)
			if btn == "LeftButton" and not showHidden and row._bagItem and not row._bagItem.bagLocked then
				-- A manual pick cancels only the automatic advance: the posting in flight keeps Publicar disabled.
				if pendingPost then pendingPost.advance = false end
				SelectBagItem(row._bagItem, "select")
			end
		end)

		bagRows[slot] = row
		return row
	end

	-- Picks the first non-bag-locked row index from preferredIdx (preferring non-NPC-marked items first).
	local function PickSellableIndex(list, preferredIdx)
		local n = #list
		if n == 0 then
			return nil
		end
		local start = math.max(1, math.min(n, tonumber(preferredIdx) or 1))
		for pass = 1, 2 do
			for offset = 0, n - 1 do
				local i = ((start - 1 + offset) % n) + 1
				local it = list[i]
				if it and not it.bagLocked and (pass == 2 or not Agio.MODULES.SellPlanner.NpcMarked(it)) then
					return i
				end
			end
		end
		return nil
	end

	RenderBags = function()
		BAG_ROW_H = Theme.Num("rowh") or 30
		lastBagsW = N.bagsBox:GetWidth() or 0
		local hiddenList = N.UpdateHiddenControls()
		do
			local prevKey = selectedItem and selectedItem.key
			-- Where the selected row was before this refresh: when the item leaves the list, the row now there is selected.
			local prevIndex = IndexOfBagItem(prevKey)
			local scanned = Agio.AH.Post.ScanSellableBags()
			local filtered = {}
			local isHiddenFn = Agio.Config and Agio.Config.IsSellItemHidden
			local isLockedFn = Agio.BagLock and Agio.BagLock.IsLocked
			for i = 1, #scanned do
				local it = scanned[i]
				if (it.bagQty or 0) > 0 and not (isHiddenFn and isHiddenFn(it.id)) then
					it.bagLocked = (isLockedFn and isLockedFn(it.id)) == true
					filtered[#filtered + 1] = it
				end
			end
			bagItems = filtered
			local matched = nil
			for i = 1, #bagItems do
				if bagItems[i].key == prevKey then
					if not bagItems[i].bagLocked then
						matched = bagItems[i]
						if selectedItem and selectedItem.offers then
							matched.offers, matched.offersAwaited = selectedItem.offers, selectedItem.offersAwaited
						end
					end
					break
				end
			end
			-- The NPC marks are read after the selected item got its live offers (the price its box opens on), and before the
			-- selection. Marked items always go last, in their current sort order among themselves (SellPlanner.MarkedLast),
			-- so a price sort never lifts them back into the auction rows.
			MarkNpcItems(bagItems)
			local function SellOrderValue(it)
				if sellOrder == "name" then
					return Agio.ItemMatch.Normalize(it.name)
				end
				if sellOrder == "price" then
					local p = BagPrice(it)
					return (p and p > 0) and p or nil
				end
				if sellOrder == "mkt" then
					-- The price read in this visit, else the latest lowest: the market value itself is never the price compared, or
					-- every item with no quote would count as 100 %. An item with no price goes last.
					local p = it.key and livePrices[it.key] or nil ---@type number|nil
					if p == nil then
						local lowest, _, lowestTag = Agio.PriceEngine.GetReference(it.key or it.id, { house = Agio.AH.GetOpenHouseKey() })
						p = lowestTag == "lowest" and lowest or nil
					end
					local market, _, tag = Agio.PriceEngine.GetReference(it.key or it.id, { market = true, house = Agio.AH.GetOpenHouseKey() })
					return Agio.MODULES.OfferColumns.PctOf(p, tag == "typical" and market or nil)
				end
				return nil
			end
			-- While a price refresh runs the prices change in place; the list is ordered once, when it ends.
			local kept = N.orderKept
			local holding = kept ~= nil and kept.order == sellOrder and kept.dir == sellOrderDir and N.refresh ~= nil and N.refresh.IsRunning()
			local values = {}
			bagItems = Agio.MODULES.ItemListSort.SortByOrder(bagItems, sellOrder, function(it)
				local value = nil
				if holding then
					value = kept.values[it.key]
				end
				if value == nil then
					value = SellOrderValue(it) or false
				end
				values[it.key] = value
				return value or nil
			end, sellOrderDir == "desc")
			N.orderKept = { order = sellOrder, dir = sellOrderDir, values = values }
			bagItems = Agio.MODULES.SellPlanner.MarkedLast(bagItems)
			N.SyncSellOrder(sellOrder, sellOrderDir)
			if matched then
				selectedItem = matched
				SyncPostQtyControls()
			elseif selectedItem then
				-- The selected item left the list (sold out, hidden, or bag-locked): the next unlocked row is selected.
				revealSelection = true
				local idx = Agio.MODULES.SellPlanner.NextSellIndex(bagItems, prevKey, prevIndex)
				idx = PickSellableIndex(bagItems, idx)
				SelectBagItem(idx and bagItems[idx] or nil, "bag")
				return
			elseif bagItems[1] then
				-- Nothing was selected yet (the first draw): pick the first unlocked row through SelectBagItem.
				local idx = PickSellableIndex(bagItems, 1)
				if idx then
					revealSelection = true
					SelectBagItem(bagItems[idx], "auto")
					return
				end
			end
		end

		for i = 1, #bagRows do
			bagRows[i]:Hide()
		end

		visibleBagRows = math.max(1, math.floor(((N.bagsBox:GetHeight() or 280) - 2) / BAG_ROW_H))
		local list = showHidden and hiddenList or bagItems
		local total = #list
		-- The header's count: the unlocked sellable bags and the hidden ones (the prototype's `.hd .sub`).
		local sellableCount = 0
		for i = 1, #bagItems do
			if not bagItems[i].bagLocked then
				sellableCount = sellableCount + 1
			end
		end
		if N.shownCount ~= sellableCount then
			N.shownCount = sellableCount
			if root.OnCountChanged then root.OnCountChanged() end
		end
		N.subFs:SetText(#hiddenList > 0 and Text("sell_sub_hidden", sellableCount, #hiddenList) or Text("sell_sub", sellableCount))
		if revealSelection then
			revealSelection = false
			if not showHidden then
				bagScrollOffset = Agio.MODULES.ItemListSort.ScrollOffset(
					Agio.MODULES.ItemListSort.IndexOf(bagItems, selectedItem), bagScrollOffset, visibleBagRows, #bagItems)
			end
		end
		local maxOff = math.max(0, total - visibleBagRows)
		if bagScrollOffset > maxOff then bagScrollOffset = maxOff end
		if bagScrollOffset < 0 then bagScrollOffset = 0 end

		if bagsScrollBar then
			bagsScrollBar:SetRange(total, visibleBagRows)
			bagsScrollBar:SetOffset(bagScrollOffset, true)
		end
		local rightPad = (bagsScrollBar and total > visibleBagRows) and -SCROLL_W or 0

		if total == 0 then
			N.bagsEmpty:Set(Text(showHidden and "sell_no_hidden_items" or "sell_no_bag_items"), "bag")
			return
		end
		N.bagsEmpty:Set(nil)

		local drawn = {}
		-- One row more than the ones that fit whole: the box cuts it, as the prototype's scrolled list does.
		for slot = 1, math.min(visibleBagRows + 1, total - bagScrollOffset) do
			local idx = slot + bagScrollOffset
			local row = EnsureBagRow(slot)
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", N.bagsBox, "TOPLEFT", 0, -((slot - 1) * BAG_ROW_H))
			row:SetPoint("TOPRIGHT", N.bagsBox, "TOPRIGHT", rightPad, -((slot - 1) * BAG_ROW_H))

			if showHidden then
				local h = hiddenList[idx]
				if not h then break end
				row._bagItem = nil
				row._tipItem = { id = h.itemID }
				row._bg:Hide()
				row._bar:Hide()
				Agio.UI.OfferGrid.PaintListRow(row, idx % 2 == 0, false)
				row._ico:SetTexture(ResolveBagIcon(h.itemID, nil))
				row._name:ClearAllPoints()
				row._name:SetPoint("LEFT", row._icoBox, "RIGHT", 9, -1)
				row._name:SetPoint("RIGHT", -88, 0)
				Agio.Theme.Text.SetComposed(row._name, function() return h.name or string.format(Text("sell_item_fallback"), tostring(h.itemID)) end)
				row._name:SetTextColor(0.85, 0.85, 0.85, 1)
				row._tag:Hide()
				row._tagBox:Hide()
				row._qty:SetText("")
				Theme.PaintItemIcon(row._icoBox)
				row._price:Hide()
				row._hideBtn:Hide()
				row._restoreBtn:Show()
				Agio.UI.FavoriteRibbon.Update(row, false, false)
				row:SetAlpha(1)
				Agio.Theme.Icons.Bind(row._restoreBtn._icon, "eye")
				if row._restoreBtn._glowTex then
					Agio.Theme.Icons.Bind(row._restoreBtn._glowTex, "eye")
				end
				row._restoreBtn._tooltip = Text("sell_restore")
				row._restoreBtn:SetScript("OnClick", function()
					if Agio.Config and Agio.Config.UnhideSellItem then
						Agio.Config.UnhideSellItem(h.itemID)
					end
					RenderBags()
				end)
				row:SetScript("OnClick", nil)
				row:Show()
			else
				local it = bagItems[idx]
				if not it then break end
				row._bagItem = it
				row._tipItem = it
				local isSel = (selectedItem and selectedItem.key == it.key) and true or false
				if isSel then
					local acc = Theme.Token("acc")
					Agio.Theme.Color(row._bg, "fill", acc[1], acc[2], acc[3], 0.12)
					Agio.Theme.Color(row._bar, "acc", acc[1], acc[2], acc[3], 1)
				end
				row._bg:SetShown(isSel)
				row._bar:SetShown(isSel)
				Agio.UI.OfferGrid.PaintListRow(row, idx % 2 == 0, isSel)
				row._ico:SetTexture(ResolveBagIcon(it.id, it.icon))
				local r, g, b = Theme.QualityColor(it.quality)
				-- The NPC tag: red in the skin's red token, read at each draw (a palette change redraws the list).
				-- The pill is as wide as its text, so the name, the count and the price keep their room at every text size.
				local npcMarked = Agio.MODULES.SellPlanner.NpcMarked(it)
				local tagW = 0
				if npcMarked then
					local red = Theme.Token("bad")
					row._tag:SetText(Text("sell_npc_tag"))
					row._tag:SetTextColor(red[1], red[2], red[3], 1)
					tagW = (Theme.MeasureText(row._tag, 60) or 60) + 2 * TAG_PAD_X
					row._tagBox:SetWidth(tagW)
					row._tagBox:Show()
					row._tag:Show()
				else
					row._tagBox:Hide()
					row._tag:Hide()
				end
				row._name:ClearAllPoints()
				row._name:SetPoint("LEFT", row._icoBox, "RIGHT", 9, -1)
				row._name:SetTextColor(r, g, b, 1)
				Theme.PaintItemIcon(row._icoBox, it.quality)
				local price = BagPrice(it)
				row._price:SetText((price and price > 0) and Agio.Money.FormatCompact(price) or "—")
				-- The shown count is the bags source of Agio.Inventory; posting still reads the slot (it.bagQty).
				local held = Agio.Inventory.GetCount(it.key, { scope = "character", sources = { "bags" } })
				row._qty:SetText(held and ("×" .. tostring(held)) or "")
				-- The name takes what the count, the tag and the price leave of the row.
				local taken = 10 + 24 + 8 + 8 + 44 + (Theme.MeasureText(row._price, 52) or 52)
				if held then
					taken = taken + 8 + (Theme.MeasureText(row._qty, 20) or 20)
				end
				if npcMarked then
					taken = taken + 8 + tagW
				end
				local rowW = row:GetWidth() or 0
				local room = rowW - taken
				if room > 0 then
					Agio.Theme.Text.Fit(row._name, it.name or "", room)
				elseif rowW > 0 and npcMarked then
					-- The tag and the price leave no room for the name, which would run under the tag. The count stays while it
					-- fits in the name's place; the icon and its tooltip still name the item (the prototype clips the same texts).
					row._name:SetText("")
					if room + 8 < 0 then
						row._qty:SetText("")
					end
				else
					row._name:SetText(it.name or "")
				end
				row._price:Show()
				row._restoreBtn:Hide()
				Agio.UI.FavoriteRibbon.Update(row, Agio.UI.FavoriteRibbon.IsFavorite(it), true)
				row._hideBtn:Show()
				if it.bagLocked then
					row:SetAlpha(0.55)
					Agio.Theme.Icons.Bind(row._hideBtn._icon, "lock")
					if row._hideBtn._glowTex then
						Agio.Theme.Icons.Bind(row._hideBtn._glowTex, "lock")
					end
					row._hideBtn._tooltip = Text("sell_bag_locked")
					row._hideBtn:SetScript("OnClick", function() end)
					row:RegisterForClicks("LeftButtonUp")
					row:SetScript("OnClick", function() end)
				else
					row:SetAlpha(1)
					Agio.Theme.Icons.Bind(row._hideBtn._icon, "eyeoff")
					if row._hideBtn._glowTex then
						Agio.Theme.Icons.Bind(row._hideBtn._glowTex, "eyeoff")
					end
					row._hideBtn._tooltip = Text("sell_hide_tip")
					row._hideBtn:SetScript("OnClick", function()
						if Agio.Config and Agio.Config.HideSellItem and it.id then
							Agio.Config.HideSellItem(it.id, it.name)
							local token = { id = it.id, name = it.name }
							lastHidden = token
							-- The "Undo" banner only lasts two seconds.
							if _G.C_Timer and type(_G.C_Timer.After) == "function" then
								_G.C_Timer.After(2, function()
									if lastHidden == token then
										lastHidden = nil
										N.UpdateHiddenControls()
									end
								end)
							end
							-- A hidden selection keeps its row: RenderBags selects the row now at its position.
							RenderBags()
							RenderComp()
							UpdateNetLine()
							if sideChart then sideChart:SetItem(selectedItem) end
						end
					end)
					row:RegisterForClicks("LeftButtonUp")
					row:SetScript("OnClick", function()
						SelectBagItem(it, "select")
					end)
				end
				row:Show()
				drawn[slot] = { row = row, key = it.key, still = it.bagLocked == true }
			end
		end
		if not showHidden then
			N.orderFade = N.orderFade or Agio.UI.OfferGrid.NewOrderFade()
			N.orderFade.Drawn(table.concat({ "bags", sellOrder, tostring(sellOrderDir), bagScrollOffset }, "|"), drawn)
		end
		SyncPostQtyMax()
	end

	-- The accent of the competition rows and the bag rows is read at each draw: a palette change draws them again.
	Theme.OnChange(function(_, reason)
		-- A new text size already placed the competition rows, when the theme refreshed the texts just before this.
		local placed = reason == "uiFontOffset" and root:IsShown() and compLayout.textSize == Theme.Text.FontOffset()
		if RenderComp and not placed then RenderComp() end
		if RenderBags then RenderBags() end
	end)
	-- A text size change re-measures the bag rows: the name's room and the NPC tag's pill are as wide as their texts.
	Theme.OnFontsChanged(function()
		if RenderBags then RenderBags() end
	end)


	-- The bag prices (BagPrice) and the selected item's competition read the price store, which changes outside this view: a
	-- full scan ends with new minimums, and a search answer stores its minimum (History365.RecordLiveMin) in a deferred commit.
	-- The repaint redraws what shows prices and selects nothing: RenderBags selects again only when the selected item left the list.
	local function RepaintPrices()
		if not root:IsShown() then
			return
		end
		RenderBags()
		RenderComp()
		if sideChart and sideChart.Refresh and selectedItem then
			sideChart:Refresh()
		end
		-- A market price that arrives repaints Publicar, whose reason is read again.
		if postBtn then
			PaintPostButton()
		end
	end

	-- The store's commit of a search answer runs in the next frame (C_Timer.After(0) in RecordLiveMin): the repaint is queued
	-- after the answer's recording, so the next frame's timers run the commit first, then this repaint.
	local function RepaintPricesNextFrame()
		local timer = _G.C_Timer
		if timer and type(timer.After) == "function" then
			timer.After(0, RepaintPrices)
		else
			RepaintPrices()
		end
	end

	N.bagsBox:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(N.bagsBox, "sell.bags", function()
			local w = N.bagsBox:GetWidth() or 0
			local nextVis = math.max(1, math.floor(((N.bagsBox:GetHeight() or 280) - 2) / BAG_ROW_H))
			-- A width change refits the names, the counts, the NPC tags and the prices; a height change that leaves the
			-- number of visible rows alone changes nothing (the extra row stays clipped by the box).
			local widthChanged = math.abs(w - lastBagsW) > 0.5
			if not widthChanged and nextVis == visibleBagRows then
				return
			end
			if RenderBags then RenderBags() end
		end)
	end)
	N.bagsBox:SetScript("OnMouseWheel", function(_, delta)
		local list = showHidden and ((Agio.Config and Agio.Config.GetHiddenSellItems and Agio.Config.GetHiddenSellItems()) or {}) or bagItems
		local maxOff = math.max(0, #list - visibleBagRows)
		local nextOff = math.max(0, math.min(maxOff, bagScrollOffset - delta))
		if nextOff ~= bagScrollOffset then
			bagScrollOffset = nextOff
			if RenderBags then RenderBags() end
		end
	end)

	N.hiddenToggleBtn:SetScript("OnClick", function()
		showHidden = not showHidden
		bagScrollOffset = 0
		RenderBags()
	end)
	N.backFromHiddenBtn:SetScript("OnClick", function()
		showHidden = false
		bagScrollOffset = 0
		RenderBags()
	end)
	N.undoBtn:SetScript("OnClick", function()
		if lastHidden and lastHidden.id and Agio.Config and Agio.Config.UnhideSellItem then
			Agio.Config.UnhideSellItem(lastHidden.id)
		end
		lastHidden = nil
		RenderBags()
	end)

	-- The bag list price refresh: uses PriceRefresh with owner "sell" (same batches, gate kind "refresh" and dispatch as
	-- Buy, quick buy lists and Deals). All state and helpers live on N to stay under Lua 5.1's 200-local limit.
	N.refreshOwnedLoading = false
	N.RefreshEntries = function()
		return Agio.MODULES.PriceRefresh.Entries(bagItems, nil)
	end
	N.RefreshBlockReason = function()
		local gate = Agio.AH and Agio.AH.Gate
		if not (gate and gate.IsAHOpen and gate.IsAHOpen()) then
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
		local PR = Agio.MODULES.PriceRefresh
		if PR.IsRunning("buy") then
			return "buy_tab"
		end
		if PR.IsRunning("quick") then
			return "quick_list"
		end
		if PR.IsRunning("deals") then
			return "deals"
		end
		return nil
	end
	N.EmitRefreshProgress = function()
		if not N.refresh then
			return
		end
		local scanner = Agio.AuctionScanner
		local status = scanner and scanner.GetFullScanStatus and scanner.GetFullScanStatus() or nil
		if status and status.state ~= "idle" then
			return
		end
		local done, total = N.refresh.Progress()
		local text = Agio.Strings.T("ah", "refresh_progress", done, total)
		N.refreshOwnedLoading = true
		if Agio.UI and Agio.UI.AHFrame and type(Agio.UI.AHFrame.SetLoading) == "function" then
			Agio.UI.AHFrame.SetLoading(true, text, done, total)
		elseif Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("AH_LOADING_STATE", true, text, done, total)
		end
	end
	N.ClearRefreshLoading = function()
		if not N.refreshOwnedLoading then
			return
		end
		N.refreshOwnedLoading = false
		local scanner = Agio.AuctionScanner
		local status = scanner and scanner.GetFullScanStatus and scanner.GetFullScanStatus() or nil
		if status and status.state ~= "idle" then
			return
		end
		if Agio.UI and Agio.UI.AHFrame and type(Agio.UI.AHFrame.SetLoading) == "function" then
			Agio.UI.AHFrame.SetLoading(false)
		elseif Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit("AH_LOADING_STATE", false, nil)
		end
	end
	N.refresh = Agio.MODULES.PriceRefresh.New({
		owner = "sell",
		now = function() return _G.GetTime and _G.GetTime() or 0 end,
		after = function(sec, fn)
			if _G.C_Timer and type(_G.C_Timer.After) == "function" then
				_G.C_Timer.After(sec, fn)
			end
		end,
		send = function(itemKeys) return Agio.AH.Query.SearchItemKeys(itemKeys) end,
		apply = function(entry, copper)
			Agio.PriceFeed.Publish({ [entry.key] = copper }, "refresh")
		end,
		guard = N.RefreshBlockReason,
		waiting = function() return Agio.AH.Gate.HasWaitingUser() end,
		onProgress = function()
			if N.refresh and N.refresh.IsRunning() then
				N.EmitRefreshProgress()
			end
			if root:IsShown() then
				RepaintPrices()
				UpdateNetLine()
			end
		end,
		onStop = function()
			N.SetRefreshBusy(false)
			N.ClearRefreshLoading()
			if root:IsShown() then
				RepaintPrices()
				UpdateNetLine()
			end
		end,
	})
	N.refreshBtn:SetScript("OnClick", function()
		if N.refresh.IsRunning() then
			N.refresh.Stop("second_click")
			return
		end
		N.SetRefreshBusy(true)
		local ok, reason = N.refresh.Start(N.RefreshEntries(), "sell")
		if ok then
			return
		end
		N.SetRefreshBusy(false)
		if reason == "fullscan" then
			Agio.Kit.Notify(Agio.Strings.T("ah", "refresh_refused_fullscan"), "warn")
		elseif reason == "sniper" then
			Agio.Kit.Notify(Agio.Strings.T("ah", "refresh_refused_sniper"), "warn")
		elseif reason == "buy_tab" then
			Agio.Kit.Notify(Agio.Strings.T("ah", "refresh_refused_buy"), "warn")
		elseif reason == "quick_list" then
			Agio.Kit.Notify(Agio.Strings.T("ah", "refresh_refused_quick"), "warn")
		elseif reason == "deals" then
			Agio.Kit.Notify(Agio.Strings.T("ah", "refresh_refused_deals"), "warn")
		elseif reason == "browse" then
			Agio.Kit.Notify(Agio.Strings.T("ah", "refresh_refused_browse"), "warn")
		elseif reason == "empty" then
			Agio.Kit.Notify(Agio.Strings.T("ah", "refresh_empty"), "info")
		end
	end)
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("FULL_SCAN_STATE", function(status)
			if N.refresh.IsRunning() and type(status) == "table" and status.state ~= "idle" then
				N.refresh.Stop("fullscan_started")
			end
		end)
	end
	if Agio.MODULES.SniperEngine and Agio.MODULES.SniperEngine.OnUpdate then
		Agio.MODULES.SniperEngine.OnUpdate(function()
			if N.refresh.IsRunning() and Agio.MODULES.SniperEngine.IsActive and Agio.MODULES.SniperEngine.IsActive() then
				N.refresh.Stop("sniper_started")
			end
		end)
	end

	maxBtn:SetScript("OnClick", function()
		if not selectedItem then return end
		if Agio.MODULES.BuyValidation.IsNonStackable(selectedItem) then
			qtyBox:SetValue(1)
			UpdateNetLine()
			return
		end
		-- Max is the largest posting this item allows: the bag, the posting cap and (item auctions) one slot.
		SyncPostQtyMax()
		qtyBox:SetValue(Agio.MODULES.SellPlanner.PostDefaultQty(selectedItem))
		UpdateNetLine()
	end)

	-- Sends the posting of `qty` units of an item in ONE message. It runs only inside a physical click (Publicar, or its
	-- second click once the NPC-pays-more warning is armed): the client blocks postings from timers and events. A posting in
	-- flight, a busy bridge or a throttled client refuses it at once (PostInFlight, or the bridge's own gate): nothing is sent,
	-- and the player clicks Publicar again.
	-- The place a posting's flight starts from (#256), read at its click: the bag row's icon when the row is on screen, else the
	-- icon of the side panel (the item the form shows). Recorded in the posting, so the flight does not depend on the row when
	-- the server answers. A posting of the same item within FLIGHT_WINDOW keeps the place of the last flight.
	local function RecentFlightStart(key)
		if lastFlight and (key == nil or lastFlight.key == key) and NowSeconds() - lastFlight.at <= FLIGHT_WINDOW then
			return lastFlight.start
		end
		return nil
	end
	local function FlightStart(item)
		local recent = RecentFlightStart(item.key)
		if recent then
			return recent
		end
		local sources = {}
		for i = 1, #bagRows do
			local r = bagRows[i]
			if r and r._bagItem and r._bagItem.key == item.key then
				sources[#sources + 1] = { frame = r._icoBox, icon = r._ico:GetTexture() }
				break
			end
		end
		local side = sideChart and sideChart.GetIconTexture and sideChart:GetIconTexture() or nil
		if side then
			sources[#sources + 1] = { frame = side:GetParent(), icon = side:GetTexture() }
		end
		return Agio.UI.SaleMotion.Start(sources)
	end

	local function PostNow(item, duration, unit, qty, clickAt)
		if PostInFlight() then
			return
		end
		local flight = FlightStart(item)
		-- The one door of a posting (Post.Submit): it reads the bag where the item is now and clamps the units.
		local ok, reason, postQty = Agio.AH.Post.Submit({
			key = item.key, qty = qty, unitPrice = unit, durationHours = duration, context = { trigger = "click", clickAt = clickAt },
		})
		if reason == Agio.Enums.PostRefusal.ITEM_GONE then
			ShowSellRefusal("item_gone", item.name)
			RenderBags()
			return
		end
		if not ok and reason == Agio.AH.Post.NEEDS_CONFIRMATION then
			-- The client holds the posting: nothing is posted until the player clicks Confirmar on Publicar (ConfirmHeldPost).
			pendingPost = {
				key = item.key, name = item.name, index = IndexOfBagItem(item.key), at = NowSeconds(), advance = true,
				awaitingConfirm = true, qty = qty, unitPrice = unit, duration = duration, flight = flight,
			}
			PaintPostButton()
			Agio.Log("info", "ah.sell", "post.confirm.armed", "The client asks for a confirmation: Publicar reads Confirmar", {
				key = item.key, qty = postQty, unitPrice = unit, durationHours = duration,
			})
			return
		end
		if not ok then
			local arg = reason == Agio.Enums.PurchaseRefusal.BUSY and Agio.AH.Gate.GetBusyKind() or item.name
			ShowSellRefusal((reason == Agio.Enums.PurchaseRefusal.THROTTLED or reason == Agio.Enums.PurchaseRefusal.BUSY) and reason or "post_rejected", arg)
			return
		end
		pendingPost = {
			key = item.key, name = item.name, index = IndexOfBagItem(item.key), at = NowSeconds(), advance = true,
			awaitingConfirm = false, qty = qty, unitPrice = unit, duration = duration, flight = flight,
		}
		PaintPostButton()
		ArmPostSafetyTimeout(pendingPost)
		Agio.Log("info", "ah.sell", "post.accepted", "Posting accepted, waiting for its confirmation", {
			key = item.key, qty = postQty, duration = duration,
		})
		NotifySell(Agio.Strings.T("ah", "sell_post_started", item.name, tostring(postQty), Agio.Money.Format(unit)), "success")
	end

	postBtn:SetScript("OnClick", function()
		-- The physical click that may start a posting: its time goes to the posting diagnostics (post.context).
		local clickAt = NowSeconds()
		local held = pendingPost
		if held and held.awaitingConfirm then
			-- Confirmar: the hardware click that confirms the posting the client holds.
			ConfirmHeldPost(held)
			return
		end
		if held then
			-- A posting is in flight and Publicar is disabled: a press that still reaches this handler posts nothing.
			local now = NowSeconds()
			Agio.Log("warn", "ah.sell", "post.click_refused", "Publicar pressed while a posting is in flight: nothing posted", {
				key = held.key, qty = held.qty, sinceSec = (now and held.at) and math.floor((now - held.at) * 10 + 0.5) / 10 or nil,
			})
			ShowSellRefusal(Agio.Enums.PurchaseRefusal.BUSY, Agio.AH.Gate.GetBusyKind())
			return
		end
		if PostInFlight() then
			return
		end
		-- A disabled Publicar is not clicked in the client; a press that still reaches here posts nothing and says why in the log.
		if not selectedItem then
			Agio.Log("debug", "ah.sell", "post.click_no_item", "Publicar pressed with no item selected: nothing posted", {})
			return
		end
		if (selectedItem.bagQty or 0) <= 0 then
			Agio.Log("warn", "ah.sell", "post.click_no_stock", "Publicar pressed for an item the bags no longer hold: nothing posted", {
				key = selectedItem.key,
			})
			return
		end
		SnapPostQtyBox()
		local qty = PostQty()
		local unit = CurrentUnitPrice()
		if unit <= 0 then
			Agio.Log("warn", "ah.sell", "post.click_no_price", "Publicar pressed with no price per unit: nothing posted", {
				key = selectedItem.key, qty = qty,
			})
			return
		end
		if not TypedQtyReads() then
			Agio.Log("warn", "ah.sell", "post.click_qty_invalid", "Publicar pressed with a quantity the box does not read: nothing posted", {
				key = selectedItem.key, limit = PostQtyLimit(),
			})
			return
		end

		-- What the click means, captured now: the selection can change while the warning is armed.
		local item, duration = selectedItem, DURATIONS[durIndex]

		-- Second click on the armed button: post exactly what was armed (same item, units, price and duration).
		if npcWarn and npcWarn.key == item.key and npcWarn.qty == qty and npcWarn.unit == unit and npcWarn.duration == duration then
			DisarmNpcWarn("posting")
			PostNow(item, duration, unit, qty, clickAt)
			return
		end
		DisarmNpcWarn("changed")

		-- The NPC pays more than this auction would after the cut and the deposit: warn and arm the button. Nothing is posted yet.
		local better = VendorBeatsAuction(qty, unit)
		if better then
			local message = Agio.Strings.T("ah", "sell_npc_pays_more",
				Agio.Money.Format(better.vendorTotal),
				Agio.Money.Format(better.netAuction)
			)
			npcWarn = { key = item.key, qty = qty, unit = unit, duration = duration }
			PaintPostButton()
			Agio.Log("info", "ah.sell", "post.npc_warn.armed", "NPC-pays-more warning shown: Publicar waits for a second click", {
				key = item.key, qty = qty, unit = unit, vendorTotal = better.vendorTotal, netAuction = better.netAuction,
			})
			AlertWarn(message)
			return
		end
		PostNow(item, duration, unit, qty, clickAt)
	end)

	-- Selects the row after a confirmed posting. While the posted item still has units in the bags it is a stack being
	-- posted in parts (Publicar posts the next part): the bag is read again, the item stays selected and its quantity
	-- (clamped to what is left), its price and its competition stay as they are. Nothing is searched here: that search
	-- would take the client's message slot the next Publicar needs, and its answer would reset the price. Once the item
	-- is sold out, the row now at its position is selected through the same path as a click (SelectBagItem).
	local function AdvancePostedSelection(posted)
		-- The list scrolls to the row that gets selected (RenderBags reveals it).
		revealSelection = true
		RenderBags()
		local idx = Agio.MODULES.SellPlanner.NextSellIndex(bagItems, posted.key, posted.index)
		-- A sold-out item moves on to the next unlocked unmarked row; a stack still in the bags keeps its own row.
		if not (idx and bagItems[idx] and bagItems[idx].key == posted.key and not bagItems[idx].bagLocked) then
			idx = PickSellableIndex(bagItems, idx)
		end
		local target = idx and bagItems[idx] or nil
		-- A bag refresh that already moved the selection onto the target (RenderBags) selected it through SelectBagItem
		-- when it was sold out, or kept it as the stack: nothing more to do.
		if target and selectedItem and selectedItem.key == target.key then
			if target.key == posted.key then
				SnapPostQtyBox()
				UpdateNetLine()
				Agio.Log("info", "ah.sell", "post.stack.continue", "The posted item still has units: its stack continues", {
					key = target.key, left = target.bagQty, qty = PostQty(),
				})
			end
			return
		end
		SelectBagItem(target, "post")
	end

	-- A confirmation later than POST_ADVANCE_WINDOW seconds after the posting is not this posting's.
	local function PostIsFresh(posted)
		local now = NowSeconds()
		return not (now and posted.at and now - posted.at > POST_ADVANCE_WINDOW)
	end

	-- Live events for SellView
	if Agio.Events and Agio.Events.RegisterWoWEvent then
		local function HandleLiveComp()
			if not root:IsShown() or not selectedItem or not selectedItem.itemKey then
				return
			end
			answeredId = Agio.ItemKey.ToID(selectedItem.itemKey)
			if pendingId == answeredId then
				pendingId = nil
			end
			ClearUpdating()
			local offers, isComm = Agio.AH.Query.GetSearchOffers(selectedItem.itemKey, selectedItem.isCommodity)
			selectedItem.offers, selectedItem.offersAwaited = offers, nil
			selectedItem.isCommodity = isComm
			-- The answer is kept for the rest of this visit: the next select of the item paints it at once (KnownOffers).
			Agio.AH.Query.RememberOffers(selectedItem.itemKey, offers, isComm)
			-- The bag row shows the cheapest live offer, and so does every other open window that uses the item.
			Agio.PriceFeed.Publish({ [selectedItem.key] = Agio.MODULES.ListPrices.CheapestUnit(offers) }, "search")
			-- Auto-fill the live minimum (falling back to market price when no live offer exists) only if user has not manually typed a price.
			-- An empty answer with no known price clears the box instead of keeping another item's price.
			if not userEditedPrice then
				SetUnitPrice(InitialUnitPrice(selectedItem))
			end
			RenderComp()
			UpdateNetLine()
			-- The price is stored by the query's central recorder, from the event. An empty answer of the selected item is an absence.
			if #offers == 0 then
				Agio.AH.Query.RecordSearchAbsent(selectedItem.itemKey)
			end
			-- The item's results are current again: the R button stops blinking (the Buy tab does the same for its list).
			Agio.AH.Buy.ClearListStale("results", "sell")
			if sideChart and sideChart.Refresh then
				sideChart:Refresh()
			end
			-- The answer stored the item's current minimum: the list and the competition show it from the next frame.
			RepaintPricesNextFrame()
		end

		-- An answer is the selected item's only when it names that item: a commodity answer carries the item id, an item
		-- answer the item key. A late answer of another item (the Buy tab's price refresh, for one) changes nothing here.
		-- An answer without its argument is taken as before.
		local function IsSelectedAnswer(answer)
			if answer == nil or not selectedItem or not selectedItem.itemKey then
				return true
			end
			if type(answer) == "table" then
				return Agio.AH.Query.SameItemKey(selectedItem.itemKey, answer)
			end
			if type(answer) == "number" then
				return Agio.ItemKey.ToID(selectedItem.itemKey) == answer
			end
			return true
		end
		local function HandleAnswer(_, answer)
			if not IsSelectedAnswer(answer) then
				Agio.Log("debug", "ah.sell", "search.answer.other", "Search answer of another item ignored: the selected item keeps its listing", {
					answerItemID = type(answer) == "table" and answer.itemID or answer,
				})
				return
			end
			HandleLiveComp()
		end

		Agio.Events.RegisterWoWEvent("COMMODITY_SEARCH_RESULTS_UPDATED", HandleAnswer)
		Agio.Events.RegisterWoWEvent("ITEM_SEARCH_RESULTS_UPDATED", HandleAnswer)
		Agio.Events.RegisterWoWEvent("BAG_UPDATE_DELAYED", function()
			if root:IsShown() then
				RenderBags()
				UpdateNetLine()
			end
		end)
		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
			DisarmNpcWarn("closed")
			DropHeldPost("closed")
			SettlePendingPost("closed")
			if N and N.refresh and N.refresh.IsRunning() then
				N.refresh.Stop("ah_closed")
			end
			ClearUpdating()
		end)

		Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_AUCTION_CREATED", function()
			local posted = SettlePendingPost("confirmed")
			-- The accepted posting flies its icon to "Mis Subastas" (#256) from the place its click recorded: the bag row may be
			-- gone by now (a whole stack posted), and the window may be closed (SaleMotion then writes its reason and nothing
			-- else happens). A further confirmation of the same posting (a stack posted in parts) flies from the same place.
			if posted then
				local start = posted.flight or RecentFlightStart(posted.key)
				if posted.flight then
					lastFlight = { key = posted.key, start = posted.flight, at = NowSeconds() }
				end
				-- A flight that fails writes its error (SafeCall) and never breaks the confirmation.
				Agio.SafeCall("ah.sell", "post.flight", Agio.UI.SaleMotion.FlyFrom, start)
			end
			if posted and posted.advance and root:IsShown() and PostIsFresh(posted) then
				AdvancePostedSelection(posted)
				return
			end
			if root:IsShown() and selectedItem and selectedItem.itemKey then
				SendSearch(selectedItem.itemKey, "post")
			end
		end)
	end

	-- What ends a posting in flight: AUCTION_HOUSE_AUCTION_CREATED (confirmed), a posting error (AH_POST_FAILED, or a game
	-- error that ended the posting's own request), or the safety timeout (ArmPostSafetyTimeout). The generic busy timeout
	-- (AH_BUSY_TIMEOUT, 5 s, also emitted for purchases) and the game errors of other requests do not re-enable Publicar.
	-- A posting that waits for the player's confirmation holds no request: nothing of the client's settles it.
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("AH_BUSY_TIMEOUT", function()
			local posted = pendingPost
			if posted and not posted.awaitingConfirm then
				local now = NowSeconds()
				Agio.Log("info", "ah.sell", "post.busy_timeout.ignored", "Busy timeout while a posting is in flight: Publicar keeps waiting", {
					key = posted.key, duration = (now and posted.at and (now - posted.at)) or nil,
				})
			end
		end)
		-- AH_REQUEST_FAILED carries the busy kind of the request the game error ended (AuctionBuyService). Only a posting's
		-- own error is the posting's: a purchase's or a search's game error leaves the posting in flight.
		Agio.Events.On("AH_REQUEST_FAILED", function(kind)
			if kind == "post" and pendingPost and not pendingPost.awaitingConfirm then
				SettlePendingPost("post_error")
			end
		end)
		-- The waiting posting was dropped by the Post service (R, or a second posting): its modal closes with it.
		Agio.Events.On("AH_POST_CANCELLED", function()
			SettlePendingPost("cancelled")
		end)
		-- The client refused the posting (AUCTION_HOUSE_POST_ERROR, handled by the Post service with its toast).
		Agio.Events.On("AH_POST_FAILED", function()
			SettlePendingPost("post_error")
		end)
		Agio.Events.On("AH_CLOSED", function()
			purchaseReload.Cancel()
		end)
		Agio.Events.On("AH_PURCHASE_SUCCEEDED", function(purchase)
			if type(purchase) ~= "table" or not selectedItem then
				return
			end
			if Agio.ItemKey.ToID(selectedItem.itemKey) == purchase.itemID then
				purchaseReload.Request(purchase.itemID)
			end
		end)
	end

	if Agio.Inventory and Agio.Inventory.Subscribe then
		-- The bags count is stored after the capture debounce: the list redraws when that source changes.
		Agio.Inventory.Subscribe(function(payload)
			if root:IsShown() and RenderBags and (payload.source == "bags" or payload.source == "config") then
				RenderBags()
			end
		end)
	end
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("OFFER_COLUMNS_CHANGED", function()
			if root:IsShown() and RenderComp then
				RenderComp()
			end
		end)
		-- A full scan's end stores the new minimums: the list and the selected item's competition repaint (Buy tab does the same).
		Agio.Events.On("FULL_SCAN_FINISHED", function()
			RepaintPrices()
		end)
		Agio.Events.On("AH_HOUSE_CHANGED", function()
			RepaintPrices()
		end)
		Agio.Events.On("FULL_SCAN_STATE", function(status)
			if type(status) == "table" and status.state == "idle" then
				RepaintPrices()
			end
		end)
		Agio.Events.On(Agio.Contracts.EVENTS.BAG_LOCK_CHANGED, function()
			if root:IsShown() and RenderBags then
				RenderBags()
			end
		end)
	end

	-- A price read anywhere (a browse, the Buy tab, the Sniper, the lists window): the bag rows of the item follow. The price
	-- the player is about to post is never written here.
	Agio.PriceFeed.Subscribe("ah.sell", {
		frame = root,
		onChange = function(keys)
			if Agio.MODULES.ListPrices.AnyShown(bagItems, keys) then
				RenderBags()
			end
		end,
	})

	-- A favorite toggled in any window (Comprar's ribbon, this list's ribbon, the Favoritos list) repaints the bag rows.
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("AH_LISTS_CHANGED", function()
			if root:IsShown() then
				RenderBags()
			end
		end)
	end

	-- The zones the guided tour lights (UI/Tours/Sell.lua reads them at each step; it never creates or changes them).
	root.tourParts = {
		bags = N.bagsBox,
		bagOrder = N.orderBtn,
		refresh = N.refreshBtn,
		hiddenToggle = N.hiddenToggleBtn,
		quantity = qtyBox,
		max = maxBtn,
		price = priceInput,
		duration = durSeg,
		net = netLine,
		competition = compCard,
		compRows = compBox,
		radar = flipBar,
		publish = postBtn,
	}

	-- The same three-column geometry as Buy and Sniper: the shared left width, gap and aside width from the window.
	function root:SetColumnWidths(leftW, sideW)
		leftWidth = tonumber(leftW) or leftWidth
		sideWidth = tonumber(sideW) or sideWidth
		compLayout.Guarded("columnBusy", function()
			N.PlaceHeading()
			N.left:SetWidth(leftWidth)
			columnGap = Theme.Num("gap") or 14
			center:ClearAllPoints()
			center:SetPoint("TOPLEFT", N.left, "TOPRIGHT", columnGap, 0)
			center:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -sideWidth, 0)
		end)
		LayoutCompArea(flipBar:IsShown())
		LayoutCompColumns()
	end
	if root.HookScript then
		root:HookScript("OnShow", function()
			LayoutCompArea(flipBar:IsShown())
			RedrawForTextSize()
		end)
	end

	function root:SetSideWidth(sideW)
		root:SetColumnWidths(leftWidth, sideW)
	end

	-- Leaving the Sell tab drops its parked search and stops a bag price refresh.
	function root:CancelParkedQuery(reason)
		if N and N.refresh and N.refresh.IsRunning() then
			N.refresh.Stop(reason or "tab_changed")
		end
		if not sellParked then
			return false
		end
		return Agio.AH.Gate.CancelUser(reason, function(kind) return kind == "search" end)
	end

	-- Fast path for 'R' key: refreshes ONLY live competition without redrawing bags or charts.
	function root:QuickRefresh()
		if selectedItem and selectedItem.itemKey then
			compSelection = nil
			SendSearch(selectedItem.itemKey, "r")
		end
	end

	function root:Refresh()
		local defDur = Agio.Config.Get("defaultSellDuration")
		for i = 1, #DURATIONS do
			if DURATIONS[i] == defDur then
				durIndex = i
				PaintDuration()
				break
			end
		end
		if selectedItem then
			SelectBagItem(selectedItem, "show")
		else
			RenderBags()
			if not selectedItem then
				RenderComp()
				UpdateNetLine()
				-- No bag item selected: the chart shows its empty state too (not the item the last tab left behind).
				if sideChart then sideChart:SetItem(nil) end
			end
		end
	end

	function root:GetSelectedItem()
		return selectedItem
	end

	-- Offline tests: selects a bag item without sending its competition search (a click on the row does that).
	function root:SelectItemForTests(item)
		answeredId = Agio.ItemKey.ToID(item.itemKey)
		SelectBagItem(item, "show")
	end

	-- Offline tests: the post quantity field (its maximum follows the selected item, see SyncPostQtyMax).
	function root:QuantityBoxForTests()
		return qtyBox
	end

	-- Offline tests: the unit price boxes (gold, silver, copper), as the player types them.
	function root:PriceBoxForTests()
		return priceInput
	end

	-- The sellable bags in the displayed order: the rows, and the order NextSellIndex advances through (read only).
	--- The items ready to sell (the count of the side navigation), nil until the bags were read.
	---@return number|nil
	function root:SellableCount()
		return N.shownCount
	end

	function root:GetBagItems()
		return bagItems
	end

	-- Offline tests: the price text each drawn bag row shows, in the order of GetBagItems (nil for a row not drawn).
	function root:GetBagRowPrices()
		local texts = {}
		for i = 1, #bagItems do
			local row = bagRows[i]
			texts[i] = (row and row:IsShown() and row._price) and row._price:GetText() or nil
		end
		return texts
	end


	-- Offline tests: the price refresh button and its PriceRefresh run.
	function root:RefreshButtonForTests()
		return N.refreshBtn
	end

	function root:PriceRefreshForTests()
		return N.refresh
	end

	return root
end
