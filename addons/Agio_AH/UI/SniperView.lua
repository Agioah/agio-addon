local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local GridHScroll = Agio.UI.GridHScroll

local function Text(key, ...)
	return Agio.Strings.T("ah", key, ...)
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		sniper_empty = {
			es = "Pulsa «Iniciar Sniper» para buscar ofertas por debajo del mercado",
			en = "Press «Start Sniper» to look for offers below the market",
		},
		sniper_empty_first = {
			es = "Haz un Full Scan para empezar. El Sniper necesita varios días de escaneos; también puedes descargar el historial desde la web de Agio.",
			en = "Run a Full Scan to get started. The Sniper needs several days of scans; you can also download the history from Agio's website.",
		},
		sniper_empty_few = {
			es = "El Sniper necesita varios días de escaneos; también puedes descargar el historial desde la web de Agio.",
			en = "The Sniper needs several days of scans; you can also download the history from Agio's website.",
		},
		sniper_data_few = {
			es = "Los datos son imprecisos sin varios días de historial.",
			en = "The data is imprecise without several days of history.",
		},
		sniper_profit_header = { es = "GANANCIA", en = "PROFIT" },
		sniper_tip_item_name = { es = "Objeto", en = "Item" },
		sniper_tip_item_help = { es = "El objeto de la oferta, o la subasta si es un objeto único.", en = "The item of the offer, or the auction when it is a single item." },
		sniper_tip_mkt_name = { es = "% del mercado", en = "% of the market" },
		sniper_tip_mkt_help = { es = "El precio de la oferta frente al precio de mercado: cuanto menor, más barata.", en = "The offer price against the market price: the lower, the cheaper." },
		sniper_tip_price_name = { es = "Precio", en = "Price" },
		sniper_tip_price_help = { es = "El precio por unidad de la oferta.", en = "The price per unit of the offer." },
		sniper_tip_profit_name = { es = "Ganancia", en = "Profit" },
		sniper_tip_profit_help = {
			es = "Lo que queda al revender, descontada la comisión de la casa de subastas. Se calcula con el precio de mercado o, si es menor, con el de las ofertas que competirían contigo.",
			en = "What is left after reselling, minus the auction house cut. It uses the market price or, when it is lower, the price of the offers you would compete with.",
		},
		sniper_title = { es = "Sniper", en = "Sniper" },
		sniper_sub = { es = "%d deals en %d objetos", en = "%d deals in %d items" },
		sniper_sum_title = { es = "Resumen", en = "Summary" },
		sniper_sum_found = { es = "Deals", en = "Deals" },
		sniper_sum_items = { es = "Objetos", en = "Items" },
		sniper_sum_checked = { es = "Lotes revisados", en = "Lots checked" },
		sniper_sum_checked_value = { es = "%d de %d", en = "%d of %d" },
		sniper_sum_profit = { es = "Ganancia potencial", en = "Potential profit" },
		sniper_best_title = { es = "Mejor deal", en = "Best deal" },
		sniper_best_price = { es = "Precio", en = "Price" },
		sniper_best_pct = { es = "% del mercado", en = "% of market" },
		sniper_best_profit = { es = "Ganancia", en = "Profit" },
		sniper_best_empty = {
			es = "Aquí verás el mejor deal: el lote más barato frente a su precio de mercado",
			en = "The best deal shows here: the cheapest lot against its market price",
		},
		sniper_col_item = { es = "OBJETO / SUBASTA", en = "ITEM / AUCTION" },
		sniper_col_mkt = { es = "% MKT", en = "% MKT" },
		sniper_col_price = { es = "PRECIO", en = "PRICE" },
		sniper_pct_label = { es = "% Mercado máx.", en = "Max % of market" },
		sniper_crowd_label = { es = "Oferta máx.", en = "Max offers" },
		sniper_crowd_unlimited = { es = "Sin límite", en = "No limit" },
		sniper_view = { es = "Ver", en = "View" },
		class_warrior = { es = "Guerrero", en = "Warrior" },
		class_paladin = { es = "Paladín", en = "Paladin" },
		class_hunter = { es = "Cazador", en = "Hunter" },
		class_rogue = { es = "Pícaro", en = "Rogue" },
		class_priest = { es = "Sacerdote", en = "Priest" },
		class_shaman = { es = "Chamán", en = "Shaman" },
		class_mage = { es = "Mago", en = "Mage" },
		class_warlock = { es = "Brujo", en = "Warlock" },
		class_druid = { es = "Druida", en = "Druid" },
		class_deathknight = { es = "Caballero de la Muerte", en = "Death Knight" },
		sniper_start = { es = "Iniciar Sniper", en = "Start Sniper" },
		sniper_resume = { es = "Reanudar", en = "Resume" },
		sniper_clear = { es = "Limpiar", en = "Clear" },
		sniper_none = { es = "Ninguna", en = "None" },
		sniper_categories = { es = "CATEGORÍAS", en = "CATEGORIES" },
		sniper_status_idle = { es = "Detenido", en = "Stopped" },
		sniper_stopped_by_user = { es = "Detenido por el usuario", en = "Stopped by the player" },
		sniper_pause_group = { es = "Pausado (grupo expandido)", en = "Paused (group expanded)" },
		sniper_stale_tag = { es = "[stale]", en = "[stale]" },
		sniper_slow_tag = { es = "Lento", en = "Slow" },
		sniper_seller_more = { es = "%s +%d", en = "%s +%d" },
		sniper_sellers_one = { es = "1 vendedor", en = "1 seller" },
		sniper_sellers_many = { es = "%d vendedores", en = "%d sellers" },
		sniper_toast_over_threshold = {
			es = "El precio ya no está bajo el umbral del Sniper.",
			en = "The price is no longer under the Sniper threshold.",
		},
		sniper_toast_below_profit = {
			es = "La subasta ya no deja ganancia.",
			en = "The lot no longer leaves a profit.",
		},
		sniper_toast_no_market = {
			es = "Sin precio de mercado no se puede validar el deal.",
			en = "Without a market price the deal cannot be validated.",
		},
		sniper_toast_invalid_lot = {
			es = "Este lote ya no es válido; espera al siguiente escaneo.",
			en = "This lot is no longer valid; wait for the next scan.",
		},
		sniper_toast_ah_closed = {
			es = "Abre la Casa de Subastas para usar el Sniper.",
			en = "Open the Auction House to use the Sniper.",
		},
		sniper_toast_unavailable = {
			es = "El Sniper no está disponible en este cliente.",
			en = "The Sniper is not available on this client.",
		},
	})
end

--- The seller part of a lot row, after its quantity: the seller's name, "+N" for the other known sellers of the same row, or the
--- number of sellers when the client gives no names (a commodity). Empty when nothing is known. Never logged.
---@param a table a result row (owner, ownerCount)
---@return string
local function SellerPart(a)
	local name = (type(a.owner) == "string" and a.owner ~= "") and a.owner or nil
	local sellers = math.floor(tonumber(a.ownerCount) or 0)
	if name then
		if sellers > 1 then
			return " · " .. Text("sniper_seller_more", name, sellers - 1)
		end
		return " · " .. name
	end
	if sellers == 1 then
		return " · " .. Text("sniper_sellers_one")
	end
	if sellers > 1 then
		return " · " .. Text("sniper_sellers_many", sellers)
	end
	return ""
end

local SniperView = {}
Agio.UI.SniperView = SniperView
--- Test hook: the seller part of a lot row (the view paints it; the tests read the text).
SniperView.SellerPartForTests = SellerPart

-- The guided tour's zones of the built view (set by Create; read through SniperView.TourZone when a step is shown). Nil before
-- the view is built.
local tourZones = nil
local tourReveal = nil

local MAX_PCT_STEPS = { 50, 60, 70, 80, 85, 90 }
-- The offer limit: more than N offers (weighted, see SniperEngine) under the max % or within 5 points of the best one hide the
-- whole item; exactly N shows it. 0 = off.
local CROWD_STEPS = { 0, 3, 5, 10 }

-- Prototype metrics (design/prototype/app.css and windows/ah-more.js, Sniper section), 1 CSS px = 1 px.
local CARD_PAD_X = 14 -- .pn.sn-card padding: 12 px 14 px
local CARD_PAD_Y = 16
local CARD_ROW_GAP = 10 -- .sn-card gap
local CTRL_H = 30 -- .sel and .bt
local SMALL_BTN_H = 24 -- .bt.sm
local CHIP_H = 26 -- .ch
local CHIP_PAD = 22 -- .ch padding 10 px each side plus its 1 px border
local CHIP_GAP = 6 -- .sn-subs gap
local SUBS_INDENT = 12 -- .sn-subs padding-left
local CAT_LINE_H = 28 -- .sn-h: a chip and its 28 px chevron button
local CAT_GAP = 8 -- .sn-cats gap
local CHEV_GAP = 6 -- the gap between a category chip and its chevron (.sn-h gap)
local PCT_COL_W = 56 -- the % MKT column: its label (39 px at the prototype's 11 px) with the cell padding at each side, at least
local CFG_CARD_H = 182 -- the threshold card: two selects, the buttons, the status line, the progress track
local SELECT_W = 110 -- the threshold selects (.sel, the prototype's w 110): the label column keeps the rest of the card's width
local PROG_H = 4 -- .prog: the track's height
local PROG_GAP = 24 -- the track's top, from the status line's top (the status line is 14 px, then 10 px)
-- The aside (.sn-aside: a 16 px inset, 12 px between blocks; .kv: 18.2 px lines, 7 px apart). Tops are from the aside's top.
local ASIDE = {
	PAD = 16,
	LINE_H = 18.2,
	ROW_STEP = 25.2,
	CAPTION_H = 15.4,
	SUMMARY_TOP = 43.4,
	RULE_TOP = 151,
	BEST_TOP = 166.4,
	ITEM_TOP = 193.8,
	ITEM_ICON = 40,
	BEST_ROWS_TOP = 249,
	EMPTY_ICON = 28,
	EMPTY_TEXT_GAP = 11, -- .empty gap (8 px) and the half leading of its first line
	EMPTY_TEXT_SPACING = 5, -- 13 px text on 18.2 px lines
	EMPTY_PAD_X = 36,
}
local HEAD_H = 28 -- .t th height
local CHILD_INDENT = 28 -- the quantity of a child lot (.t tr.sub td:first-child, past the expand column)
local ICON_LEFT = 22 -- the item icon of a group row, after its expand marker (the marker sits in the 8 px cell padding)
local CELL_PAD = 8 -- the padding of a table cell at each side (the prototype's .sn-main .t td, padding 0 8px)
local MIN_COLUMN_GAP = 4 -- the least room between the profit column's edge and the Buy / View column (plus the cell padding)
local ICON_SIZE = 18
local CAT_SCROLL_STEP = 28

--- The visible name of a BiS class token (the engine owns the token -> name map, shared with the configuration).
local function BisClassName(token)
	local Engine = Agio.MODULES and Agio.MODULES.SniperEngine
	return (Engine and Engine.BisClassName and Engine.BisClassName(token)) or tostring(token or "")
end

local function FormatCrowdStep(lots)
	local value = math.floor(tonumber(lots) or 0)
	if value <= 0 then
		return Text("sniper_crowd_unlimited")
	end
	return tostring(value)
end

--- The label of a market threshold, and of a stored one that is not in the list (shown as it is, with its %).
local function PctLabel(value)
	return tostring(value) .. "%"
end

--- The colour code of a theme token, for the coloured parts of a row's text.
local function Hex(token)
	local r, g, b = Agio.Theme.Get(token)
	return string.format("|cff%02X%02X%02X", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end

--- The prototype's percent tone (pctCls): under 95 good, 95 to 105 the text colour, 105 to 120 warn, above 120 bad.
local function PctToken(pct)
	if pct < 95 then
		return "good"
	elseif pct <= 105 then
		return "text"
	elseif pct <= 120 then
		return "warn"
	end
	return "bad"
end

local function ResolveIcon(itemID, icon)
	-- Shared core chain: a known icon is validated (nil, 0 and "" are rejected) before any client call.
	local info = Agio.ItemInfo
	if info and type(info.ResolveIcon) == "function" then
		return info.ResolveIcon({ id = itemID }, icon) or info.DEFAULT_ICON or 134400
	end
	return 134400
end

--- Fills the Sniper's aside as the prototype does: the summary rows, a rule, then the best deal or its empty state.
---@param aside Frame
---@return fun(groups: table[], checked: number, queued: number) refresh
local function CreateAside(aside)
	local Theme = Agio.Theme

	local function Caption(key, top)
		local fs = Theme.CreateText(aside, "caps", "muted")
		fs:SetPoint("LEFT", aside, "TOPLEFT", ASIDE.PAD, -(top + ASIDE.CAPTION_H / 2))
		Theme.Text.SetComposed(fs, function() return Theme.Text.Caps(Text(key)) end)
		return fs
	end
	local function Row(key, top)
		local y = Theme.Text.MiddleY("body") - (top + ASIDE.LINE_H / 2)
		local value = Theme.CreateText(aside, "body", "text")
		value:SetPoint("RIGHT", aside, "TOPRIGHT", -ASIDE.PAD, y)
		value:SetJustifyH("RIGHT")
		value:SetWordWrap(false)
		local label = Theme.CreateText(aside, "body", "muted")
		label:SetPoint("LEFT", aside, "TOPLEFT", ASIDE.PAD, y)
		label:SetPoint("RIGHT", value, "LEFT", -12, 0)
		label:SetJustifyH("LEFT")
		label:SetWordWrap(false)
		label:SetText(Text(key))
		return { label = label, value = value }
	end

	Caption("sniper_sum_title", ASIDE.PAD)
	local summary = {}
	for i, key in ipairs({ "sniper_sum_found", "sniper_sum_items", "sniper_sum_checked", "sniper_sum_profit" }) do
		summary[i] = Row(key, ASIDE.SUMMARY_TOP + (i - 1) * ASIDE.ROW_STEP)
	end
	local rule = aside:CreateTexture(nil, "ARTWORK")
	rule:SetHeight(1)
	rule:SetPoint("TOPLEFT", aside, "TOPLEFT", ASIDE.PAD, -ASIDE.RULE_TOP)
	rule:SetPoint("TOPRIGHT", aside, "TOPRIGHT", -ASIDE.PAD, -ASIDE.RULE_TOP)
	local ruleTok = Theme.Token("rule")
	Theme.Color(rule, "fill", ruleTok.r, ruleTok.g, ruleTok.b, ruleTok.a)

	local bestTitle = Caption("sniper_best_title", ASIDE.BEST_TOP)
	local bestItem = CreateFrame("Frame", nil, aside)
	bestItem:SetHeight(ASIDE.ITEM_ICON)
	bestItem:SetPoint("TOPLEFT", aside, "TOPLEFT", ASIDE.PAD, -ASIDE.ITEM_TOP)
	bestItem:SetPoint("TOPRIGHT", aside, "TOPRIGHT", -ASIDE.PAD, -ASIDE.ITEM_TOP)
	local iconBox = CreateFrame("Frame", nil, bestItem)
	iconBox:SetSize(ASIDE.ITEM_ICON, ASIDE.ITEM_ICON)
	iconBox:SetPoint("TOPLEFT", 0, 0)
	-- The icon has its own frame above the box: the box's paint would cover a texture of the box.
	local iconHolder = CreateFrame("Frame", nil, iconBox)
	iconHolder:SetPoint("TOPLEFT", 1, -1)
	iconHolder:SetPoint("BOTTOMRIGHT", -1, 1)
	iconHolder:SetFrameLevel(iconBox:GetFrameLevel() + 3)
	local icon = iconHolder:CreateTexture(nil, "OVERLAY")
	icon:SetAllPoints(iconHolder)
	icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	Theme.PaintItemIcon(iconBox, nil, icon)
	local name = Theme.CreateText(bestItem, "body", "text")
	name:SetPoint("LEFT", iconBox, "RIGHT", 8, Theme.Text.MiddleY("body"))
	name:SetPoint("RIGHT", bestItem, "RIGHT", 0, 0)
	name:SetJustifyH("LEFT")
	name:SetWordWrap(false)
	local best = nil
	bestItem:EnableMouse(true)
	bestItem:SetScript("OnEnter", function(self)
		if best then
			Agio.Kit.ShowItemTooltip(self, best)
		end
	end)
	bestItem:SetScript("OnLeave", function()
		Agio.Kit.HideItemTooltip()
	end)
	local bestRows = {}
	for i, key in ipairs({ "sniper_best_price", "sniper_best_pct", "sniper_best_profit" }) do
		bestRows[i] = Row(key, ASIDE.BEST_ROWS_TOP + (i - 1) * ASIDE.ROW_STEP)
	end

	-- The empty block fills the best deal block below its caption; its icon and text are centred in that box by anchors.
	local emptyBox = CreateFrame("Frame", nil, aside)
	emptyBox:SetPoint("TOPLEFT", aside, "TOPLEFT", 0, -(ASIDE.BEST_TOP + ASIDE.CAPTION_H))
	emptyBox:SetPoint("BOTTOMRIGHT", aside, "BOTTOMRIGHT", 0, 0)
	local emptyGroup = CreateFrame("Frame", nil, emptyBox)
	emptyGroup:SetPoint("CENTER", emptyBox, "CENTER", 0, 0)
	local emptyIcon = emptyGroup:CreateTexture(nil, "ARTWORK")
	emptyIcon:SetSize(ASIDE.EMPTY_ICON, ASIDE.EMPTY_ICON)
	emptyIcon:SetPoint("TOP", emptyGroup, "TOP", 0, 0)
	Theme.Icon(emptyIcon, "search", "muted")
	local emptyText = Theme.CreateText(emptyGroup, "body", "muted")
	emptyText:SetPoint("TOP", emptyIcon, "BOTTOM", 0, -ASIDE.EMPTY_TEXT_GAP)
	emptyText:SetJustifyH("CENTER")
	emptyText:SetWordWrap(true)
	emptyText:SetSpacing(ASIDE.EMPTY_TEXT_SPACING)
	emptyText:SetText(Text("sniper_best_empty"))
	-- The text wraps in the box width less its side padding; the group is as tall as the icon and the wrapped text.
	local function LayoutEmpty()
		local w = math.max(0, (emptyBox:GetWidth() or 0) - 2 * ASIDE.EMPTY_PAD_X)
		emptyText:SetWidth(w)
		emptyGroup:SetSize(w, ASIDE.EMPTY_ICON + ASIDE.EMPTY_TEXT_GAP + math.ceil(emptyText:GetStringHeight() or 0))
	end
	emptyBox:SetScript("OnSizeChanged", LayoutEmpty)

	return function(groups, checked, queued)
		local lots, profit = 0, 0
		for i = 1, #groups do
			local auctions = groups[i].auctions or {}
			for j = 1, #auctions do
				lots = lots + 1
				profit = profit + math.max(0, tonumber(auctions[j].estProfit) or 0)
			end
		end
		summary[1].value:SetText(tostring(lots))
		summary[2].value:SetText(tostring(#groups))
		summary[3].value:SetText(Text("sniper_sum_checked_value", checked, queued))
		summary[4].value:SetText(Hex("good") .. (profit == 0 and "+" or "") .. Agio.Money.FormatCompact(profit, true) .. "|r")

		-- The groups come sorted by their % of the market, and the lots of a group by unit price: the first is the best one.
		best = groups[1]
		local lot = best and best.auctions and best.auctions[1]
		local shown = lot ~= nil
		bestTitle:SetShown(shown)
		bestItem:SetShown(shown)
		for i = 1, #bestRows do
			bestRows[i].label:SetShown(shown)
			bestRows[i].value:SetShown(shown)
		end
		emptyIcon:SetShown(not shown)
		emptyText:SetShown(not shown)
		if not shown then
			return
		end
		icon:SetTexture(ResolveIcon(best.itemID, best.icon))
		Theme.PaintItemIcon(iconBox, best.quality)
		name:SetText(best.name or Text("sell_item_fallback", tostring(best.itemID)))
		local r, g, b = Theme.QualityColor(best.quality)
		name:SetTextColor(r, g, b, 1)
		local pct = lot.pctMarket or 0
		local gain = lot.estProfit or 0
		bestRows[1].value:SetText(Agio.Money.FormatCompact(lot.buyout or 0))
		bestRows[2].value:SetText(string.format("%s%.0f%%|r", Hex(PctToken(math.floor(pct + 0.5))), pct))
		bestRows[3].value:SetText(Hex(gain >= 0 and "good" or "bad") .. Agio.Money.FormatCompact(gain, true) .. "|r")
	end
end

--- The Sniper view (SniperView.Create): its root frame and the methods the Auction House window and the tests call on it.
---@class AHSniperView: Frame
---@field SetColumnWidths fun(self: AHSniperView, leftW: number, sideW: number)
---@field SetSideWidth fun(self: AHSniperView, sideW: number)
---@field QuickRefresh fun(self: AHSniperView)
---@field Refresh fun(self: AHSniperView)
---@field GetSelectedItem fun(self: AHSniperView): table|nil
---@field SelectItemForTests fun(self: AHSniperView, group: table|nil)
---@field SetBisExpandedForTests fun(self: AHSniperView, expanded: boolean)
---@field SetGroupExpandedForTests fun(self: AHSniperView, groupKey: string, expanded: boolean)
---@field SetCategoryExpandedForTests fun(self: AHSniperView, catId: string|nil, expanded: boolean)

--- A chip of the category list (pooled): a category, a BiS class or a subcategory.
---@class AHSniperChip: Button
---@field _label FontString

--- A result row of the Sniper's lot list (pooled): a group of lots or one of its child lots.
---@class AHSniperListRow: Button
---@field _nameRender (fun(): string)|nil builds the item name again, to cut it to its column
---@field _bg Texture
---@field _arrow Texture
---@field _rule Texture
---@field _ico Texture
---@field _name FontString
---@field _tipHit Frame
---@field _slowBadge Frame
---@field _slowText FontString
---@field _isSlow boolean
---@field _view Frame
---@field _pct FontString
---@field _price FontString
---@field _profit FontString
---@field _buy AHOfferBuyButton
---@field _ver Button
---@field _group table|nil the lot group the row shows
---@field _isChild boolean
---@field _onRowClick function|nil

---@param parent Frame
---@param sideChart AHSideChartPanel
---@param aside Frame|nil the aside of the summary (AHFrame's sniperAside); a hidden frame when nil
---@return AHSniperView
function SniperView.Create(parent, sideChart, executePurchase, aside)
	local Theme = Agio.Theme
	local Engine = Agio.MODULES and Agio.MODULES.SniperEngine
	-- The scan's selection is a preference: this window writes it through Agio.Config.ChangeSniperSelection with the rules of
	-- Core/SniperSelection.lua, and the three thresholds through Agio.Config.Set. This is the one documented exception to the
	-- configuration rule (AGENTS.md): nothing else in this window writes a preference.
	local Rules = Agio.SniperSelection
	local function ChangeSelection(change)
		Agio.Config.ChangeSniperSelection(change)
	end
	local function ScanClasses()
		return (Engine and Engine.GetBisClasses and Engine.GetBisClasses()) or {}
	end

	local root = CreateFrame("Frame", nil, parent)
	---@cast root AHSniperView
	root:SetAllPoints()

	local expandedGroups = {}
	-- Session-only expansion of the category tree (BiS classes and the real subcategories). The selections themselves are
	-- persisted by the engine.
	local bisExpanded = false
	local expandedCats = {}
	local selectedItem = nil
	local catScrollOffset = 0
	local catContentH = 0
	local catLines = {}
	local listScrollOffset = 0
	local visibleListRows = 14
	local listRows = {}
	local LIST_ROW_H = Theme.Num("rowh") or 30 -- .t td height (--rowh)
	local flatEntries = {}
	local chipPool, chipUsed = {}, 0
	local chevPool, chevUsed = {}, 0

	local RenderCategories, RenderResults, SyncControls
	local layoutBusy = false
	-- Runs fn with the layout flag set and always clears it: an error is raised again, and it never leaves the layout blocked.
	local function GuardedLayout(fn)
		if layoutBusy then
			return
		end
		layoutBusy = true
		local ok, err = pcall(fn)
		layoutBusy = false
		if not ok then
			error(err, 0)
		end
	end

	-- Page header: the title and the count of deals and items, on the same band as Buy and Sell.
	local titleFs = Theme.CreateText(root, "h2", "text")
	Theme.Heading.SetTitle(titleFs, function() return Text("sniper_title") end)
	local subText = Theme.CreateText(root, "body", "dim")
	subText:SetWordWrap(false)
	subText:SetText(Text("sniper_sub", 0, 0))

	local columnGap = Theme.Num("gap") or 14
	local leftWidth, sideWidth = 262, 280

	-- Left column: the threshold card (top) and the category card (bottom), both the prototype's .pn panels, starting at
	-- the same line as the Buy and Sell containers.
	local left = CreateFrame("Frame", nil, root)
	left:SetWidth(leftWidth)
	local function PlaceHeading()
		Theme.Heading.Place(root, titleFs, subText, 0)
		left:ClearAllPoints()
		left:SetPoint("TOPLEFT", root, "TOPLEFT", 0, -Theme.Heading.Metrics().height)
		left:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", 0, 0)
	end
	PlaceHeading()

	local CARD_GAP = 12
	local cfgCard = CreateFrame("Frame", nil, left)
	cfgCard:SetHeight(CFG_CARD_H)
	cfgCard:SetPoint("TOPLEFT", left, "TOPLEFT", 0, 0)
	cfgCard:SetPoint("TOPRIGHT", left, "TOPRIGHT", 0, 0)
	Theme.Paint(cfgCard, "panel")

	-- The two thresholds (.sn-thr): a label and a select on each row, the select at the right. A choice writes its preference
	-- through Config.Set (the Sniper window's exception, addon/AGENTS.md), and the scan restarts on CONFIG_CHANGED.
	local function ThresholdRow(index, labelKey, select)
		local top = CARD_PAD_Y + (index - 1) * (CTRL_H + CARD_ROW_GAP)
		select:SetPoint("TOPRIGHT", cfgCard, "TOPRIGHT", -CARD_PAD_X, -top)
		-- The threshold labels are the prototype's 13 px regular text (.sn-thr), and wrap in the room left of the select.
		local label = Theme.CreateText(cfgCard, "text", 12)
		label:SetPoint("LEFT", cfgCard, "TOPLEFT", CARD_PAD_X, -(top + CTRL_H / 2))
		label:SetPoint("RIGHT", select, "LEFT", -8, 0)
		label:SetJustifyH("LEFT")
		label:SetWordWrap(true)
		label:SetText(Text(labelKey))
		return label
	end

	-- The options of the market threshold, each in the colour of its market tone (the scale of PctToken), and of the crowd limit.
	local pctItems = {}
	for i = 1, #MAX_PCT_STEPS do
		local value = MAX_PCT_STEPS[i]
		pctItems[i] = { id = value, label = PctLabel(value), tone = PctToken(value) }
	end
	local crowdItems = {}
	for i = 1, #CROWD_STEPS do
		local value = CROWD_STEPS[i]
		crowdItems[i] = { id = value, label = function() return FormatCrowdStep(value) end }
	end
	-- Both selects are as wide as their widest option, so a new value never moves them.
	local pctSel = Theme.Choice.CreateSelect(cfgCard, pctItems, 80, function(id)
		Agio.Config.Set("sniperMaxPct", id)
		SyncControls()
	end, {
		minWidth = SELECT_W,
		fixedWidth = true,
		labelOf = PctLabel,
		toneOf = function(value)
			return PctToken(tonumber(value) or 0)
		end,
	})
	local crowdSel = Theme.Choice.CreateSelect(cfgCard, crowdItems, 0, function(id)
		Agio.Config.Set("sniperMaxCrowdLots", id)
		SyncControls()
	end, {
		minWidth = SELECT_W,
		fixedWidth = true,
		labelOf = FormatCrowdStep,
	})
	local pctLabel = ThresholdRow(1, "sniper_pct_label", pctSel)
	local crowdLabel = ThresholdRow(2, "sniper_crowd_label", crowdSel)

	local buttonsTop = CARD_PAD_Y + 2 * (CTRL_H + CARD_ROW_GAP)
	local startBtn = Theme.Button.Create(cfgCard, { text = Text("sniper_start"), variant = "primary", icon = "play", width = 116, height = CTRL_H })
	startBtn:SetPoint("TOPLEFT", cfgCard, "TOPLEFT", CARD_PAD_X, -buttonsTop)
	Theme.SetButtonActive(startBtn, true)

	local clearBtn = Theme.Button.Create(cfgCard, { text = Text("sniper_clear"), variant = "small", icon = "trash", width = 58, height = SMALL_BTN_H })
	clearBtn:SetPoint("LEFT", startBtn, "RIGHT", 8, 0)
	-- The same Clear as an icon only (as the addon's other icon buttons): its text is its tooltip. It takes the place of the text
	-- button when the pair of Start and Clear does not fit the card (FitCardButtons).
	local clearIconOpts = { size = SMALL_BTN_H, iconSize = 12, token = "dim", tooltip = Text("sniper_clear") }
	local clearIcon = Theme.Button.CreateIcon(cfgCard, "trash", clearIconOpts)
	clearIcon:SetPoint("LEFT", startBtn, "RIGHT", 8, 0)
	clearIcon:Hide()
	--- A frame's width as a number (0 while it is not measured).
	local function WidthOf(frame)
		local w = frame:GetWidth()
		return type(w) == "number" and w or 0
	end
	--- Clear is shown as its text when the pair fits the card's inner width, else as its icon. Start keeps its label: its text is
	--- the one that gets shorter (a shorter translation) when it alone does not fit. Run when the card or a label changes.
	local function FitCardButtons()
		clearBtn:SetText(Text("sniper_clear"))
		clearIconOpts.tooltip = Text("sniper_clear")
		local room = WidthOf(cfgCard) - 2 * CARD_PAD_X
		local pair = WidthOf(startBtn) + 8 + WidthOf(clearBtn)
		local iconOnly = room > 0 and pair > room
		clearBtn:SetShown(not iconOnly)
		clearIcon:SetShown(iconOnly)
	end
	FitCardButtons()

	local statusTxt = Theme.CreateText(cfgCard, "muted", 11)
	statusTxt:SetPoint("TOPLEFT", cfgCard, "TOPLEFT", CARD_PAD_X, -(buttonsTop + CTRL_H + CARD_ROW_GAP))
	statusTxt:SetPoint("RIGHT", cfgCard, "RIGHT", -CARD_PAD_X, 0)
	statusTxt:SetJustifyH("LEFT")
	statusTxt:SetWordWrap(false)
	statusTxt:SetText(Text("sniper_status_idle"))

	-- The progress track under the status line (the prototype's .prog: 4 px, the hover tint as the track, the accent as the
	-- fill). It shows the share of the queue the scan has reviewed; idle it stays empty.
	local progTrack = CreateFrame("Frame", nil, cfgCard)
	progTrack:SetHeight(PROG_H)
	progTrack:SetPoint("TOPLEFT", cfgCard, "TOPLEFT", CARD_PAD_X, -(buttonsTop + CTRL_H + CARD_ROW_GAP + PROG_GAP))
	progTrack:SetPoint("TOPRIGHT", cfgCard, "TOPRIGHT", -CARD_PAD_X, -(buttonsTop + CTRL_H + CARD_ROW_GAP + PROG_GAP))
	Theme.Paint(progTrack, "progress")
	local progFill = progTrack:CreateTexture(nil, "ARTWORK")
	progFill:SetPoint("TOPLEFT", progTrack, "TOPLEFT", 0, 0)
	progFill:SetPoint("BOTTOMLEFT", progTrack, "BOTTOMLEFT", 0, 0)
	progFill:Hide()
	local progRatio = 0
	local function PaintProgFill()
		local r, g, b, a = Theme.Get("acc")
		Theme.Color(progFill, "fill", r, g, b, a or 1)
	end
	local function LayoutProgFill()
		if progRatio <= 0.001 then
			progFill:Hide()
			return
		end
		progFill:SetWidth(math.max(1, (progTrack:GetWidth() or 0) * progRatio))
		progFill:Show()
	end
	PaintProgFill()
	if Theme.OnChange then
		Theme.OnChange(PaintProgFill)
	end
	progTrack:SetScript("OnSizeChanged", LayoutProgFill)
	local function SetProgress(ratio)
		progRatio = math.max(0, math.min(1, tonumber(ratio) or 0))
		LayoutProgFill()
	end

	-- Category card (.pn.sn-card): the header with All / None, then the chips and their expanders.
	local catsCard = CreateFrame("Frame", nil, left)
	catsCard:SetPoint("TOPLEFT", left, "TOPLEFT", 0, -(CFG_CARD_H + CARD_GAP))
	catsCard:SetPoint("BOTTOMRIGHT", left, "BOTTOMRIGHT", 0, 0)
	Theme.Paint(catsCard, "panel")

	local catsHdr = Theme.CreateText(catsCard, "section", 10)
	catsHdr:SetPoint("LEFT", catsCard, "TOPLEFT", CARD_PAD_X, -(CARD_PAD_Y + SMALL_BTN_H / 2))
	catsHdr:SetText(Text("sniper_categories"))

	local btnNoneCats = Theme.Button.Create(catsCard, { text = Text("sniper_none"), variant = "small", width = 54, height = SMALL_BTN_H })
	btnNoneCats:SetPoint("TOPRIGHT", catsCard, "TOPRIGHT", -CARD_PAD_X, -CARD_PAD_Y)

	local btnAllCats = Theme.Button.Create(catsCard, { text = Text("filter_all"), variant = "small", width = 46, height = SMALL_BTN_H })
	btnAllCats:SetPoint("RIGHT", btnNoneCats, "LEFT", -8, 0)

	local catsBox = CreateFrame("Frame", nil, catsCard)
	catsBox:SetPoint("TOPLEFT", catsCard, "TOPLEFT", CARD_PAD_X, -(CARD_PAD_Y + SMALL_BTN_H + CARD_ROW_GAP))
	catsBox:SetPoint("BOTTOMRIGHT", catsCard, "BOTTOMRIGHT", -CARD_PAD_X, CARD_PAD_Y)
	catsBox:SetClipsChildren(true)
	catsBox:EnableMouseWheel(true)

	-- Measures the width of a chip's text (one hidden string, the chip roles' size).
	local measureFS = catsBox:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	Theme.Text.Apply(measureFS, "text", 12)
	measureFS:Hide()

	local catsScrollBar = Agio.UI and Agio.UI.CreateSlimScrollBar and Agio.UI.CreateSlimScrollBar(catsBox, {
		width = 5,
		onScroll = function(offset)
			local nextOff = math.floor((offset or 0) + 0.5)
			if nextOff ~= catScrollOffset then
				catScrollOffset = nextOff
				if RenderCategories then RenderCategories() end
			end
		end,
	})
	if catsScrollBar then
		catsScrollBar:SetPoint("TOPRIGHT", catsBox, "TOPRIGHT", -2, -2)
		catsScrollBar:SetPoint("BOTTOMRIGHT", catsBox, "BOTTOMRIGHT", -2, 2)
		catsScrollBar:SetFrameLevel(catsBox:GetFrameLevel() + 5)
	end

	-- The aside is AHFrame's; a hidden frame stands in when none is given.
	local FillAside = CreateAside(aside or CreateFrame("Frame", nil, root))
	local function RefreshAside(groups)
		local checked, queued = 0, 0
		if Engine and Engine.GetProgress then
			checked, queued = Engine.GetProgress()
		end
		FillAside(groups, checked, queued)
	end

	-- Center column: the result table (.pn.tw): the header row, then the lots.
	local center = CreateFrame("Frame", nil, root)
	center:SetPoint("TOPLEFT", left, "TOPRIGHT", columnGap, 0)
	center:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -sideWidth, 0)
	center:SetClipsChildren(true)
	Theme.Paint(center, "panel")

	local colHdr = CreateFrame("Frame", nil, center)
	colHdr:SetHeight(HEAD_H)
	colHdr:SetPoint("TOPLEFT", 0, 0)
	colHdr:SetPoint("TOPRIGHT", 0, 0)
	colHdr:SetClipsChildren(true)
	Theme.Paint(colHdr, "table.header")
	-- The % / price / profit columns scroll inside this clipped view when the grid is wider than the window.
	local resultHdrView = CreateFrame("Frame", nil, colHdr)
	resultHdrView:SetClipsChildren(true)

	local hObj = Theme.CreateText(colHdr, "colhead", 10)
	hObj:SetPoint("LEFT", CELL_PAD, 0)
	hObj:SetText(Text("sniper_col_item"))

	local hPct = Theme.CreateText(resultHdrView, "colhead", 10)
	hPct:SetText(Text("sniper_col_mkt"))

	local hPrice = Theme.CreateText(resultHdrView, "colhead", 10)
	hPrice:SetText(Text("sniper_col_price"))

	local hProfit = Theme.CreateText(resultHdrView, "colhead", 10)
	hProfit:SetText(Text("sniper_profit_header"))

	-- Each header label has a hover zone with its column tooltip (the full name and what it means, Kit.InstallColumnTip). The
	-- zones are placed with their labels in the layout, so they scroll with the columns they name.
	local function HeaderZone(parent, tipKey)
		local zone = CreateFrame("Frame", nil, parent)
		Agio.Kit.InstallColumnTip(zone, function()
			return Agio.Kit.ColumnTipText(Text(tipKey .. "_name"), Text(tipKey .. "_help"))
		end)
		return zone
	end
	local zObj = HeaderZone(colHdr, "sniper_tip_item")
	local zHdrs = {
		HeaderZone(resultHdrView, "sniper_tip_mkt"),
		HeaderZone(resultHdrView, "sniper_tip_price"),
		HeaderZone(resultHdrView, "sniper_tip_profit"),
	}

	-- The header slot of the Buy column has no text; it scrolls with the other header labels.
	local hBuy = Theme.CreateText(resultHdrView, "colhead", 10)

	-- The data notice (Sniper texts, SniperEngine.GetDataNotice "few"): a muted line between the header and the lots, shown
	-- while the open house has one or two Full Scan days and no market data. The lots start below it, and its height is
	-- measured at each layout, so it never overlaps the lots at the maximum text size.
	local NOTICE_PAD = 6
	local noticeTxt = Theme.CreateText(center, "muted", 11)
	noticeTxt:SetPoint("TOPLEFT", center, "TOPLEFT", CELL_PAD, -(HEAD_H + NOTICE_PAD))
	noticeTxt:SetJustifyH("LEFT")
	noticeTxt:SetWordWrap(true)
	noticeTxt:Hide()
	local noticeH = 0

	local listBox = CreateFrame("Frame", nil, center)
	local function AnchorListBox()
		listBox:ClearAllPoints()
		listBox:SetPoint("TOPLEFT", 0, -(HEAD_H + noticeH))
		listBox:SetPoint("BOTTOMRIGHT", 0, 0)
	end
	AnchorListBox()
	listBox:SetClipsChildren(true)
	listBox:EnableMouseWheel(true)

	-- The prototype's .empty: the info glyph over the text, both in the middle of the area under the header.
	local emptyState = Agio.UI.OfferGrid.CreateListEmpty(listBox)
	emptyState:Set(Text("sniper_empty"), "info")

	local listScrollBar = Agio.UI and Agio.UI.CreateSlimScrollBar and Agio.UI.CreateSlimScrollBar(listBox, {
		width = 5,
		onScroll = function(offset)
			local nextOff = math.floor((offset or 0) + 0.5)
			if nextOff ~= listScrollOffset then
				listScrollOffset = nextOff
				if RenderResults then RenderResults() end
			end
		end,
	})
	if listScrollBar then
		listScrollBar:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", -2, -2)
		listScrollBar:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -2, 2)
		listScrollBar:SetFrameLevel(listBox:GetFrameLevel() + 5)
	end

	-- Horizontal scroll of the result columns: the item name stays pinned on the left and the % / price / profit columns
	-- move inside a clipped view, in the header and in every row; the Buy button is the last of those columns.
	local resultHScroll = 0
	local resultHBar = nil
	-- Right inset of the result rows (0, or -9 with the scroll bar), published by RenderResults.
	local resultRowsPad = 0

	-- The item name gives way: it is cut with an ellipsis to the room of its column (row._nameRoom, set by the layout).
	local function FitRowName(row)
		if row._nameRender and row._nameRoom then
			Agio.Theme.Text.Fit(row._name, row._nameRender, row._nameRoom)
		end
	end

	local function LayoutResultColumns()
		-- The rows span the box: resultRowsPad on the right.
		local w = (listBox:GetWidth() or 460) + resultRowsPad
		local compact = w < 440
		local numAlign = "RIGHT"
		local profitR = compact and -74 or -80
		local priceR = compact and -142 or -166
		local pctR = compact and -212 or -252
		-- The Buy / View column (buyW wide, buyGap after the profit column) is the last scrolling column and ends rightPad
		-- from the right edge of the row. Its width is the widest buy label (OfferGrid.BuyWidth) or the group row's View
		-- label, whichever is wider (the width the buttons keep, Kit.FitButtonToLabels), so it never moves when a label
		-- switches to "Confirmar". The pinned name column takes the rest.
		local buyW = math.max(Agio.UI.OfferGrid.BuyWidth(64), Agio.Kit.LabelsWidth({ Text("sniper_view") }, 44))
		local buyGap, rightPad = 6, 6
		-- The numeric columns end before the Buy / View column, at least MIN_COLUMN_GAP px before its left edge: when its
		-- label is wider than the room the columns leave (a long translation), the three numeric columns move left together.
		local shift = math.min(0, (w - rightPad - buyW - MIN_COLUMN_GAP) - (w + profitR))
		profitR, priceR, pctR = profitR + shift, priceR + shift, pctR + shift
		local priceW = math.max(40, priceR - pctR)
		local profitW = math.max(40, profitR - priceR)
		-- The % MKT column is at least its prototype width, and wider when its label is (at a larger text size).
		local pctW = math.max(PCT_COL_W, (Theme.MeasureText(hPct) or 0) + 2 * CELL_PAD)
		local widths = { pctW, priceW, profitW, buyGap + buyW }
		local nameMin = compact and 150 or 190
		local plan = GridHScroll.Plan(CELL_PAD + nameMin, widths, w - rightPad)
		GridHScroll.Report("sniperResults", plan)
		local scrollW = pctW + priceW + profitW + buyGap + buyW

		local colX, viewLeft, nameW, buyX
		if plan.fits then
			viewLeft = w + pctR - pctW
			colX = { viewLeft, viewLeft + pctW, viewLeft + pctW + priceW }
			buyX = w - rightPad - buyW
			nameW = viewLeft - CELL_PAD
		else
			viewLeft = CELL_PAD + nameMin
			colX = { viewLeft, viewLeft + pctW, viewLeft + pctW + priceW }
			buyX = viewLeft + pctW + priceW + profitW + buyGap
			nameW = nameMin
		end
		resultHScroll = GridHScroll.ClampOffset(resultHScroll, plan.maxOffset)
		if resultHBar then
			resultHBar:SetRange(scrollW, plan.viewW)
			resultHBar:SetOffset(resultHScroll, true)
			resultHBar:SetShown(not plan.fits)
		end
		-- The rows stop above the bar while the columns scroll.
		listBox:SetPoint("BOTTOMRIGHT", center, "BOTTOMRIGHT", 0, plan.fits and 0 or (8 + GridHScroll.BAR_H + 4))

		resultHdrView:ClearAllPoints()
		resultHdrView:SetPoint("TOPLEFT", colHdr, "TOPLEFT", viewLeft, 0)
		resultHdrView:SetPoint("BOTTOMRIGHT", colHdr, "BOTTOMRIGHT", -rightPad, 0)

		hObj:ClearAllPoints()
		hObj:SetPoint("LEFT", colHdr, "LEFT", CELL_PAD, 0)
		hObj:SetWidth(nameW)
		hObj:SetWordWrap(false)
		hObj:SetJustifyH("LEFT")
		zObj:ClearAllPoints()
		zObj:SetPoint("LEFT", colHdr, "LEFT", CELL_PAD, 0)
		zObj:SetSize(nameW, HEAD_H)
		local hdrs = { hPct, hPrice, hProfit }
		for i = 1, #hdrs do
			hdrs[i]:ClearAllPoints()
			hdrs[i]:SetPoint("LEFT", resultHdrView, "LEFT", GridHScroll.CellX(colX[i], viewLeft, resultHScroll), 0)
			hdrs[i]:SetWidth(widths[i] - CELL_PAD)
			hdrs[i]:SetWordWrap(false)
			Agio.Theme.Text.SetAlign(hdrs[i], numAlign)
			zHdrs[i]:ClearAllPoints()
			zHdrs[i]:SetPoint("LEFT", resultHdrView, "LEFT", GridHScroll.CellX(colX[i], viewLeft, resultHScroll), 0)
			zHdrs[i]:SetSize(widths[i] - CELL_PAD, HEAD_H)
		end
		hBuy:ClearAllPoints()
		hBuy:SetPoint("LEFT", resultHdrView, "LEFT", GridHScroll.CellX(buyX, viewLeft, resultHScroll), 0)
		hBuy:SetWidth(buyW)

		for i = 1, #listRows do
			local row = listRows[i]
			row._view:ClearAllPoints()
			row._view:SetPoint("TOPLEFT", row, "TOPLEFT", viewLeft, 0)
			row._view:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -rightPad, 0)
			local cells = { row._pct, row._price, row._profit }
			for j = 1, #cells do
				cells[j]:ClearAllPoints()
				cells[j]:SetPoint("LEFT", row._view, "LEFT", GridHScroll.CellX(colX[j], viewLeft, resultHScroll), 0)
				cells[j]:SetWidth(widths[j] - CELL_PAD)
				Agio.Theme.Text.SetAlign(cells[j], numAlign)
			end
			row._buy:ClearAllPoints()
			row._buy:SetPoint("LEFT", row._view, "LEFT", GridHScroll.CellX(buyX, viewLeft, resultHScroll), 0)
			row._ver:ClearAllPoints()
			row._ver:SetPoint("LEFT", row._view, "LEFT", GridHScroll.CellX(buyX, viewLeft, resultHScroll), 0)
			row._name:ClearAllPoints()
			if row._isChild then
				row._name:SetPoint("LEFT", row, "LEFT", CHILD_INDENT, 0)
			else
				row._name:SetPoint("LEFT", row._ico, "RIGHT", 6, 0)
			end
			row._name:SetJustifyH("LEFT")
			local badgeW = 0
			if not row._isChild and row._isSlow then
				local tw = Theme.MeasureText(row._slowText, 0) or 0
				badgeW = math.ceil(tw) + 12
				row._slowBadge:SetSize(badgeW, 16)
				row._slowText:SetText(Text("sniper_slow_tag"))
				row._slowBadge:Show()
			else
				row._slowBadge:Hide()
			end
			local badgeReserve = badgeW > 0 and (badgeW + 6) or 0
			row._nameRoom = math.max(40, nameW - (row._isChild and CHILD_INDENT or ICON_LEFT + ICON_SIZE + 6) - CELL_PAD - badgeReserve)
			row._name:SetWidth(row._nameRoom)
			FitRowName(row)
			if badgeW > 0 then
				row._slowBadge:ClearAllPoints()
				local textW = math.min(row._nameRoom, math.ceil(row._name:GetStringWidth() or 0))
				row._slowBadge:SetPoint("LEFT", row._name, "LEFT", textW + 6, 0)
			end
		end
	end

	local function SelectSniperItem(group)
		selectedItem = group
		if sideChart then
			sideChart:SetItem(group)
		end
	end

	local function GetCategoryList()
		if Engine and type(Engine.GetCategories) == "function" then
			return Engine.GetCategories() or {}
		end
		return (Agio.AH.Query.GetCategories and Agio.AH.Query.GetCategories()) or {}
	end

	local function AllBisClassesEnabled(classes)
		if type(classes) ~= "table" or #classes == 0 then
			return false
		end
		for i = 1, #classes do
			if classes[i].enabled == false then
				return false
			end
		end
		return true
	end

	local function AllSubCategoriesEnabled(cfg, subs)
		if type(subs) ~= "table" or #subs == 0 then
			return false
		end
		for i = 1, #subs do
			if type(cfg.subCategories) == "table" and cfg.subCategories[subs[i].id] == false then
				return false
			end
		end
		return true
	end

	-- A chip: the pill of a category, a BiS class or a subcategory. Pooled; its look follows its state.
	local function AcquireChip()
		chipUsed = chipUsed + 1
		local chip = chipPool[chipUsed]
		if not chip then
			chip = CreateFrame("Button", nil, catsBox)
			---@cast chip AHSniperChip
			chip:SetHeight(CHIP_H)
			chip._label = Theme.CreateText(chip, "text", 12)
			chip._label:SetPoint("CENTER", chip, "CENTER", 0, 0)
			chip._label:SetJustifyH("CENTER")
			chip._label:SetWordWrap(false)
			chipPool[chipUsed] = chip
		end
		return chip
	end

	local function AcquireChevron()
		chevUsed = chevUsed + 1
		local btn = chevPool[chevUsed]
		if not btn then
			btn = Theme.Button.CreateIcon(catsBox, "chevron_down", { size = CAT_LINE_H, iconSize = 14, token = "dim" })
			chevPool[chevUsed] = btn
		end
		return btn
	end

	--- Lays the category tree out in pixels: one line per category (chip and chevron), then its BiS classes or real
	--- subcategories as chips that wrap in rows (.sn-subs). Returns the lines and the content height.
	local function LayoutCategories(cats, cfg, maxW)
		local lines = {}
		local y = 0
		for i = 1, #cats do
			local cat = cats[i]
			local hasClasses = type(cat.classes) == "table" and #cat.classes > 0
			local hasSubs = type(cat.subCategories) == "table" and #cat.subCategories > 0
			local hasChildren = hasClasses or hasSubs
			local allChildren = hasClasses and AllBisClassesEnabled(cat.classes)
				or (hasSubs and AllSubCategoriesEnabled(cfg, cat.subCategories))
			local parentOn = cfg.categories[cat.id] == true
			local parentChecked = hasChildren and (parentOn and allChildren) or ((not hasChildren) and parentOn)
			local isBis = cat.id == "bis_leveling"
			local open
			if isBis then
				open = bisExpanded and hasClasses
			else
				open = expandedCats[cat.id] and hasSubs
			end
			local label = cat.name or tostring(cat.id)
			local line = { kind = "cat", cat = cat, y = y, h = CAT_LINE_H, label = label, on = parentChecked,
				hasChildren = hasChildren, open = open and true or false, isBis = isBis }
			measureFS:SetText(label)
			line.chipW = math.max(28, (Theme.MeasureText(measureFS) or 40) + CHIP_PAD)
			line.chevX = line.chipW + CHEV_GAP
			lines[#lines + 1] = line
			y = y + CAT_LINE_H
			if open then
				local items = {}
				if isBis then
					for j = 1, #cat.classes do
						local cls = cat.classes[j]
						items[#items + 1] = { kind = "class", cat = cat, cls = cls, label = BisClassName(cls.token), on = cls.enabled ~= false }
					end
				else
					for j = 1, #cat.subCategories do
						local sub = cat.subCategories[j]
						local subOn = parentOn and not (type(cfg.subCategories) == "table" and cfg.subCategories[sub.id] == false)
						items[#items + 1] = { kind = "sub", cat = cat, sub = sub, label = sub.name or tostring(sub.id), on = subOn }
					end
				end
				local block = { kind = "flow", y = y, items = items }
				-- Wrap the chips into rows: a chip that does not fit moves to the next row (.sn-subs flex-wrap, gap 6 px).
				local x, rowY = SUBS_INDENT, CHIP_GAP
				for j = 1, #items do
					local it = items[j]
					measureFS:SetText(it.label)
					it.w = math.max(28, (Theme.MeasureText(measureFS) or 40) + CHIP_PAD)
					if x + it.w > maxW and x > SUBS_INDENT then
						x = SUBS_INDENT
						rowY = rowY + CHIP_H + CHIP_GAP
					end
					it.x = x
					it.y = rowY
					x = x + it.w + CHIP_GAP
				end
				block.h = (#items > 0) and (rowY + CHIP_H) or 0
				lines[#lines + 1] = block
				y = y + block.h
			end
			y = y + CAT_GAP
		end
		if y > 0 then
			y = y - CAT_GAP
		end
		return lines, y
	end

	RenderCategories = function()
		local cats = GetCategoryList()
		local cfg = Engine and Engine.GetSelection and Engine.GetSelection() or { categories = {} }
		local viewH = catsBox:GetHeight() or 200
		local fullW = catsBox:GetWidth() or 200
		local lines, contentH = LayoutCategories(cats, cfg, fullW)
		if contentH > viewH then
			-- A scroll bar takes its gutter: lay out again in the narrower width.
			lines, contentH = LayoutCategories(cats, cfg, fullW - 10)
		end
		catLines = lines
		catContentH = contentH

		local maxOff = math.max(0, contentH - viewH)
		if catScrollOffset > maxOff then catScrollOffset = maxOff end
		if catScrollOffset < 0 then catScrollOffset = 0 end
		if catsScrollBar then
			catsScrollBar:SetRange(contentH, viewH)
			catsScrollBar:SetOffset(catScrollOffset, true)
			catsScrollBar:SetShown(contentH > viewH)
		end

		for i = 1, #chipPool do
			chipPool[i]:Hide()
		end
		for i = 1, #chevPool do
			chevPool[i]:Hide()
		end
		chipUsed, chevUsed = 0, 0

		local off = catScrollOffset
		for i = 1, #lines do
			local line = lines[i]
			if line.kind == "cat" then
				local top = line.y - off
				if top + line.h > 0 and top < viewH then
					local cat = line.cat
					local chip = AcquireChip()
					chip:ClearAllPoints()
					chip:SetPoint("TOPLEFT", catsBox, "TOPLEFT", 0, -(top + (CAT_LINE_H - CHIP_H) / 2))
					chip:SetWidth(line.chipW)
					Theme.Paint(chip, "chip", { active = line.on })
					Theme.Text.Apply(chip._label, line.on and "text" or "dim", 12)
					chip._label:SetText(line.label)
					chip:SetScript("OnClick", function()
						local catsNow, classes = GetCategoryList(), ScanClasses()
						if line.hasChildren and type(cat.classes) == "table" and #cat.classes > 0 then
							ChangeSelection(function(sel) return Rules.SetAllBisClasses(sel, classes, not line.on) end)
						elseif line.hasChildren then
							ChangeSelection(function(sel) return Rules.SetAllSubCategories(sel, catsNow, cat.id, not line.on) end)
						else
							ChangeSelection(function(sel) return Rules.SetCategory(sel, catsNow, cat.id, not line.on, classes) end)
						end
						RenderCategories()
					end)
					chip:Show()

					if line.hasChildren then
						local chev = AcquireChevron()
						chev._iconName = line.open and "chevron_up" or "chevron_down"
						chev:Restyle()
						chev:ClearAllPoints()
						chev:SetPoint("TOPLEFT", catsBox, "TOPLEFT", line.chevX, -top)
						chev:SetScript("OnClick", function()
							if line.isBis then
								bisExpanded = not bisExpanded
							else
								expandedCats[cat.id] = not expandedCats[cat.id]
							end
							RenderCategories()
						end)
						chev:Show()
					end
				end
			else
				local blockTop = line.y - off
				if blockTop + line.h > 0 and blockTop < viewH then
					for j = 1, #line.items do
						local it = line.items[j]
						local top = blockTop + CHIP_GAP + it.y
						if top + CHIP_H > 0 and top < viewH then
							local chip = AcquireChip()
							chip:ClearAllPoints()
							chip:SetPoint("TOPLEFT", catsBox, "TOPLEFT", it.x, -top)
							chip:SetWidth(it.w)
							Theme.Paint(chip, "chip", { active = it.on })
							Theme.Text.Apply(chip._label, it.on and "text" or "dim", 12)
							chip._label:SetText(it.label)
							chip:SetScript("OnClick", function()
								local catsNow, classes = GetCategoryList(), ScanClasses()
								if it.kind == "class" then
									ChangeSelection(function(sel) return Rules.SetBisClass(sel, classes, it.cls.token, it.cls.enabled == false) end)
								else
									ChangeSelection(function(sel) return Rules.SetSubCategory(sel, catsNow, it.cat.id, it.sub.id, not it.on) end)
								end
								RenderCategories()
							end)
							chip:Show()
						end
					end
				end
			end
		end

	end

	-- One result row: the group's item (name, icon, the lot count) or one of its child lots (quantity and stale tag).
	local function EnsureResultRow(slot)
		local row = listRows[slot]
		if row then
			return row
		end
		row = CreateFrame("Button", nil, listBox)
		---@cast row AHSniperListRow
		row:SetHeight(LIST_ROW_H)
		row._bg = row:CreateTexture(nil, "BACKGROUND")
		row._bg:SetAllPoints()

		-- The prototype's row rule: a 1 px line under every row (td border-bottom).
		row._rule = row:CreateTexture(nil, "BORDER")
		row._rule:SetHeight(1)
		row._rule:SetPoint("BOTTOMLEFT", row, "BOTTOMLEFT", 0, 0)
		row._rule:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", 0, 0)

		-- The expand marker is the core plus / minus icon (the game font has no arrow glyphs: they render as "...").
		row._arrow = row:CreateTexture(nil, "ARTWORK")
		row._arrow:SetPoint("LEFT", CELL_PAD, 0)
		row._arrow:SetSize(12, 12)

		row._ico = row:CreateTexture(nil, "ARTWORK")
		row._ico:SetSize(ICON_SIZE, ICON_SIZE)
		row._ico:SetPoint("LEFT", ICON_LEFT, 0)
		row._ico:SetTexCoord(0.08, 0.92, 0.08, 0.92)

		row._name = Theme.CreateText(row, "cell", 12)
		row._name:SetWordWrap(false)

		row._slowBadge = CreateFrame("Frame", nil, row)
		row._slowBadge:SetSize(44, 16)
		Theme.Paint(row._slowBadge, "badge.warn")
		row._slowText = Theme.CreateText(row._slowBadge, "small", "warn")
		row._slowText:SetPoint("CENTER", row._slowBadge, "CENTER", 0, 0)
		row._slowText:SetWordWrap(false)
		row._slowText:SetText(Text("sniper_slow_tag"))
		row._slowBadge:Hide()

		row._tipHit = CreateFrame("Frame", nil, row)
		row._tipHit:SetPoint("TOPLEFT", row._ico, "TOPLEFT", 0, 2)
		row._tipHit:SetPoint("BOTTOMRIGHT", row._name, "BOTTOMRIGHT", 0, -2)
		row._tipHit:EnableMouse(true)
		row._tipHit:SetScript("OnEnter", function(self)
			local g = row._group
			if not g or row._isChild then return end
			if Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
				Agio.Kit.ShowItemTooltip(self, g)
			end
		end)
		row._tipHit:SetScript("OnLeave", function()
			if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
				Agio.Kit.HideItemTooltip()
			end
		end)
		row._tipHit:SetScript("OnMouseUp", function(_, btn)
			if btn == "LeftButton" and row._onRowClick and not Agio.UI.ItemDrag.JustDragged() then
				row._onRowClick()
			end
		end)

		row._view = CreateFrame("Frame", nil, row)
		row._view:SetClipsChildren(true)
		row._pct = Theme.CreateText(row._view, "cell", 12)
		row._price = Theme.CreateText(row._view, "cell", 12)
		row._profit = Theme.CreateText(row._view, "cell", 12)

		row._buy = Agio.UI.OfferGrid.CreateBuyButton(row._view, 64, SMALL_BTN_H)
		row._buy:Hide()

		-- The group row's button: loads that item in the Buy tab (all its auctions and quantities) without buying. It is
		-- sized to its own label, not to Comprar.
		row._ver = Theme.Button.Create(row._view, { text = Text("sniper_view"), variant = "small", width = 44, height = SMALL_BTN_H })
		Agio.Kit.FitButtonToLabels(row._ver, { Text("sniper_view") }, 44)
		row._ver:SetScript("OnClick", function()
			local g = row._group
			if not g then
				return
			end
			local itemID = tonumber(g.itemID or g.id)
			local AH = Agio.UI and Agio.UI.AHFrame
			if itemID and AH and type(AH.ShowBuyItem) == "function" then
				AH.ShowBuyItem(itemID)
			end
		end)
		row._ver:Hide()

		-- Group rows and their child auction rows are the same pooled frames: both carry the group (row._group), so one
		-- bind covers the result rows and the child rows. The item is the group's item.
		local function GroupItemDrag(button)
			local g = button._group
			local id = g and tonumber(g.itemID)
			if not id then return nil end
			return id, { kind = "ah" }
		end
		Agio.UI.ItemDrag.BindSource(row, GroupItemDrag)
		-- The overlay over the icon and the name is a mouse-enabled child: it is a drag source too (same item, the row's group).
		Agio.UI.ItemDrag.BindSource(row._tipHit, function()
			return GroupItemDrag(row)
		end)

		listRows[slot] = row
		return row
	end

	-- The data notice of the open house, nil with Agio Sync present or with enough data (three or more scan days, or
	-- market data). "first" is no scan day, "few" one or two days.
	local function DataNoticeState()
		local Sync = Agio.Sync
		if Sync and type(Sync.IsPresent) == "function" and Sync.IsPresent() == true then
			return nil
		end
		local notice = Engine and Engine.GetDataNotice and Engine.GetDataNotice() or nil
		if notice == "first" or notice == "few" then
			return notice
		end
		return nil
	end

	-- The text of the empty lots list: the Full Scan and scan-days hint while the open house has no market data.
	local function EmptyText()
		local notice = DataNoticeState()
		if notice == "first" then
			return Text("sniper_empty_first")
		elseif notice == "few" then
			return Text("sniper_empty_few")
		end
		return Text("sniper_empty")
	end

	-- Shows the notice line when the open house has one or two scan days (and no market data), and lays the lots out below it.
	local function LayoutNotice()
		local h = 0
		if noticeTxt:IsShown() then
			local w = center:GetWidth() or 0
			if w > 2 * CELL_PAD then
				noticeTxt:SetWidth(w - 2 * CELL_PAD)
			end
			h = math.ceil(noticeTxt:GetStringHeight() or 0) + 2 * NOTICE_PAD
		end
		if h ~= noticeH then
			noticeH = h
			AnchorListBox()
		end
	end
	local function ApplyNotice()
		if DataNoticeState() == "few" then
			noticeTxt:SetText(Text("sniper_data_few"))
			noticeTxt:Show()
		else
			noticeTxt:Hide()
		end
		LayoutNotice()
	end
	center:HookScript("OnSizeChanged", function()
		LayoutNotice()
	end)

	RenderResults = function()
		local groups = (Engine and Engine.GetGroups and Engine.GetGroups()) or {}
		local lots = 0
		for i = 1, #groups do
			lots = lots + #(groups[i].auctions or {})
		end
		subText:SetText(Text("sniper_sub", lots, #groups))
		ApplyNotice()
		RefreshAside(groups)
		flatEntries = {}
		for i = 1, #groups do
			local g = groups[i]
			flatEntries[#flatEntries + 1] = { kind = "group", group = g }
			if expandedGroups[g.key] then
				for j = 1, #g.auctions do
					flatEntries[#flatEntries + 1] = { kind = "child", group = g, auction = g.auctions[j] }
				end
			end
		end

		LIST_ROW_H = Theme.Num("rowh") or 30
		visibleListRows = math.max(1, math.floor((listBox:GetHeight() or 280) / LIST_ROW_H))
		local total = #flatEntries
		local maxOff = math.max(0, total - visibleListRows)
		if listScrollOffset > maxOff then listScrollOffset = maxOff end
		if listScrollOffset < 0 then listScrollOffset = 0 end

		if listScrollBar then
			listScrollBar:SetRange(total, visibleListRows)
			listScrollBar:SetOffset(listScrollOffset, true)
			listScrollBar:SetShown(total > visibleListRows)
		end
		local rightPad = (listScrollBar and total > visibleListRows) and -9 or 0
		resultRowsPad = rightPad

		for i = 1, #listRows do
			listRows[i]:Hide()
		end

		if total == 0 then
			emptyState:Set(EmptyText(), "info")
			return
		end
		emptyState:Set(nil)

		for slot = 1, math.min(visibleListRows, total) do
			local idx = slot + listScrollOffset
			local entry = flatEntries[idx]
			if not entry then break end
			local row = EnsureResultRow(slot)
			row:ClearAllPoints()
			row:SetHeight(LIST_ROW_H)
			row:SetPoint("TOPLEFT", listBox, "TOPLEFT", 0, -((slot - 1) * LIST_ROW_H))
			row:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", rightPad, -((slot - 1) * LIST_ROW_H))
			local rule = Theme.Token("rule")
			Theme.Color(row._rule, "fill", rule.r, rule.g, rule.b, rule.a)

			if entry.kind == "group" then
				local g = entry.group
				local isExp = expandedGroups[g.key] == true
				row._isChild = false
				row._group = g
				row._tipHit:Show()
				Agio.Theme.Icons.Bind(row._arrow, isExp and "minus" or "plus", { tint = "text" })
				row._arrow:Show()
				Theme.Text.Apply(row._name, "cell", 12)
				row._ico:SetTexture(ResolveIcon(g.itemID, g.icon))
				row._ico:Show()

				local isSel = (selectedItem and selectedItem.itemID == g.itemID)
				-- The selected row takes the accent tint and its bar (.t tr.on); the others the stripe of even rows.
				Theme.Selection(row._bg, isSel and 1 or 0)
				if not isSel then
					Theme.Stripe(row._bg, idx % 2 == 1, nil, nil, 0, 0, 0)
				end

				local r, gr, b = Theme.QualityColor(g.quality)
				local countSuffix = string.format(" %s(%d)|r", Hex("muted"), #g.auctions)
				local PE = Agio.PriceEngine
				local perDay = (PE and type(PE.GetDemand) == "function") and PE.GetDemand(g.key or g.itemID) or nil
				row._isSlow = PE ~= nil and type(PE.IsSlowSeller) == "function" and PE.IsSlowSeller(perDay) == true
				row._nameRender = function() return (g.name or Text("sell_item_fallback", tostring(g.itemID))) .. countSuffix end
				Agio.Theme.Text.SetComposed(row._name, row._nameRender)
				FitRowName(row)
				row._name:SetTextColor(r, gr, b, 1)

				local pct = g.bestPctMarket or 0
				row._pct:SetText(string.format("%s%.0f%%|r", Hex(PctToken(math.floor(pct + 0.5))), pct))
				row._price:SetText(Agio.Money.FormatCompact(g.bestUnitPrice or 0))
				row._profit:SetText(Agio.Money.FormatCompact(g.bestProfit or 0, true))
				row._buy:Hide()
				row._ver:Show()

				local function OnGroupClick()
					-- Expanding and collapsing never pauses the scan: the list keeps updating while it is open.
					local nextExp = not expandedGroups[g.key]
					expandedGroups[g.key] = nextExp or nil
					SelectSniperItem(g)
					RenderResults()
				end
				row._onRowClick = OnGroupClick
				row:SetScript("OnClick", OnGroupClick)
			else
				local g = entry.group
				local a = entry.auction
				row._isChild = true
				row._isSlow = false
				row._slowBadge:Hide()
				row._group = g
				row._tipHit:Hide()
				row._arrow:Hide()
				row._ico:Hide()
				Theme.Selection(row._bg, 0)
				-- A child lot sits on the side tone (.t tr.sub: side at 50 %).
				local side = Theme.Token("side")
				Theme.Color(row._bg, "fill", side.r, side.g, side.b, 0.5)

				local count, stale = a.count or 1, a.stale
				-- The row is the quantity, the seller part (a name, "+N" or the seller count) and the stale tag. It is a render:
				-- it follows the language (Agio.Theme.Text.SetComposed) and is cut with an ellipsis to its column (FitRowName).
				Theme.Text.Apply(row._name, "dim", 11)
				row._nameRender = function()
					local staleTag = stale and ("  " .. Hex("warn") .. Text("sniper_stale_tag") .. "|r") or ""
					return string.format("x%d%s%s", count, SellerPart(a), staleTag)
				end
				Agio.Theme.Text.SetComposed(row._name, row._nameRender)
				FitRowName(row)

				row._pct:SetText(string.format("%s%.0f%%|r", Hex(PctToken(math.floor((a.pctMarket or 0) + 0.5))), a.pctMarket or 0))
				row._price:SetText(Agio.Money.FormatCompact(a.buyout or 0))
				row._profit:SetText(Agio.Money.FormatCompact(a.estProfit or 0, true))

				row._buy:Show()
				row._ver:Hide()
				Agio.UI.OfferGrid.BindBuyButton(row._buy, Agio.MODULES.BuyValidation.OfferKey(Engine.ToOffer(a)))
				row._buy:SetEnabled((Engine and Engine.CanBuyNow and Engine.CanBuyNow(a, g)) == true)
				row._buy:SetScript("OnClick", function(self)
					if not Engine or not executePurchase then return end
					if not Engine.CanBuyNow(a, g) then return end
					-- Each sniper row is one atomic lot. Validate it against the Sniper's own
					-- thresholds and buy only that lot (never the Buy tab quantity or a range).
					local okBuy, why = Engine.CheckBuy(a)
					if not okBuy then
						local notify = function(message, kind)
							Agio.Kit.Notify(message, kind or "info")
						end
						if why == "over_threshold" then
							notify(Text("sniper_toast_over_threshold"), "warn")
						elseif why == "below_profit" then
							notify(Text("sniper_toast_below_profit"), "warn")
						elseif why == "no_market" then
							notify(Text("sniper_toast_no_market"), "warn")
						else
							notify(Text("sniper_toast_invalid_lot"), "warn")
						end
						return
					end
					-- A click on a button that already buys starts no attempt: it must not pause the scan.
					local offer = Engine.ToOffer(a)
					local state = Agio.MODULES.BuyCoordinator.GetButtonState(Agio.MODULES.BuyValidation.OfferKey(offer))
					if state == Agio.Enums.BuyButtonState.IN_FLIGHT then
						return
					end
					Engine.BeginBuy(a)
					executePurchase({ source = "sniper", item = g, offer = offer, onEnd = function(purchased, reason)
						Engine.EndBuy(a, purchased == true, reason)
						RenderResults()
					end })
				end)

				local function OnChildClick()
					SelectSniperItem(g)
					RenderResults()
				end
				row._onRowClick = OnChildClick
				row:RegisterForClicks("LeftButtonUp")
				row:SetScript("OnClick", OnChildClick)
			end
			row:Show()
		end
		LayoutResultColumns()
	end
	-- The colours of the rows and the chips are read at each draw: a palette change draws them again, so an open window takes it at once.
	Theme.OnChange(function()
		if RenderResults then RenderResults() end
		if RenderCategories then RenderCategories() end
	end)
	-- A text size change re-places the heading, and re-measures the category chips and the result columns.
	Theme.OnFontsChanged(function()
		GuardedLayout(function()
			PlaceHeading()
			if RenderCategories then RenderCategories() end
			if RenderResults then RenderResults() end
		end)
	end)

	SyncControls = function()
		local th = Engine and Engine.GetThresholds and Engine.GetThresholds() or { maxPct = 80, maxCrowdLots = 0 }
		-- A select is written only when its value differs, so a refresh does not repaint it.
		if pctSel._active ~= th.maxPct then
			pctSel:SetValue(th.maxPct)
		end
		if crowdSel._active ~= th.maxCrowdLots then
			crowdSel:SetValue(th.maxCrowdLots)
		end
		local st, msg = "IDLE", Text("sniper_status_idle")
		if Engine and Engine.GetState then
			st, msg = Engine.GetState()
		end
		local active = Engine and Engine.IsActive and Engine.IsActive() or false
		startBtn:SetText(active and Text("scan_stop") or ((st == "PAUSED") and Text("sniper_resume") or Text("sniper_start")))
		startBtn:SetIcon(active and "stop" or "play")
		Theme.SetButtonActive(startBtn, active)
		FitCardButtons()
		statusTxt:SetText(msg or Text("sniper_status_idle"))
		local checked, queued = 0, 0
		if Engine and Engine.GetProgress then
			checked, queued = Engine.GetProgress()
		end
		SetProgress(queued > 0 and (checked / queued) or 0)
	end

	-- A change of a threshold in the configuration (or a reset of its page) updates the selects at once.
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("CONFIG_CHANGED", function(key)
			if key == "sniperMaxPct" or key == "sniperMaxCrowdLots" then
				SyncControls()
			end
		end)
		-- A Full Scan that ends adds a scan day: the data notice and the empty text follow it at once.
		Agio.Events.On("FULL_SCAN_FINISHED", function()
			if RenderResults then RenderResults() end
		end)
	end

	startBtn:SetScript("OnClick", function()
		if not Engine then return end
		local st = Engine.GetState()
		if st == "WAIT_READY" or st == "QUERYING" then
			Engine.Stop(Text("sniper_stopped_by_user"))
		elseif st == "PAUSED" then
			Engine.Resume()
		else
			local ok, reason = Engine.Start()
			if not ok then
				local notify = function(message, kind)
					Agio.Kit.Notify(message, kind or "info")
				end
				if reason == Agio.Enums.PurchaseRefusal.AH_CLOSED then
					notify(Text("sniper_toast_ah_closed"), "warn")
				else
					notify(Text("sniper_toast_unavailable"), "error")
				end
			end
		end
		SyncControls()
	end)

	local function OnClearClick()
		if not Engine then return end
		expandedGroups = {}
		Engine.ClearResults()
		RenderResults()
	end
	clearBtn:SetScript("OnClick", OnClearClick)
	clearIcon:SetScript("OnClick", OnClearClick)

	btnAllCats:SetScript("OnClick", function()
		ChangeSelection(function(sel) return Rules.SetAllCategories(sel, GetCategoryList(), ScanClasses(), true) end)
		RenderCategories()
	end)

	btnNoneCats:SetScript("OnClick", function()
		ChangeSelection(function(sel) return Rules.SetAllCategories(sel, GetCategoryList(), ScanClasses(), false) end)
		RenderCategories()
	end)

	catsBox:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(catsBox, "sniper.cats", RenderCategories)
	end)
	catsBox:SetScript("OnMouseWheel", function(_, delta)
		local viewH = catsBox:GetHeight() or 200
		local maxOff = math.max(0, catContentH - viewH)
		local nextOff = math.max(0, math.min(maxOff, catScrollOffset - delta * CAT_SCROLL_STEP))
		if nextOff ~= catScrollOffset then
			catScrollOffset = nextOff
			RenderCategories()
		end
	end)

	listBox:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(listBox, "sniper.list", function()
			GuardedLayout(function()
				local nextVis = math.max(1, math.floor((listBox:GetHeight() or 280) / LIST_ROW_H))
				local changed = (nextVis ~= visibleListRows)
				visibleListRows = nextVis
				LayoutResultColumns()
				if changed then
					RenderResults()
				end
			end)
		end)
	end)
	-- The bar under the rows: shown only while the columns are wider than the grid.
	resultHBar = GridHScroll.CreateBar(center, {
		onScroll = function(off)
			resultHScroll = off
			LayoutResultColumns()
		end,
	})
	resultHBar:SetPoint("BOTTOMLEFT", center, "BOTTOMLEFT", 8, 8)
	resultHBar:SetPoint("BOTTOMRIGHT", center, "BOTTOMRIGHT", -8, 8)
	listBox:SetScript("OnMouseWheel", function(_, delta)
		-- Shift + wheel scrolls the columns horizontally, the wheel alone the rows.
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			if resultHBar then resultHBar:SetOffset(resultHBar:GetOffset() - (delta * GridHScroll.WHEEL_STEP)) end
			return
		end
		local maxOff = math.max(0, #flatEntries - visibleListRows)
		local nextOff = math.max(0, math.min(maxOff, listScrollOffset - delta))
		if nextOff ~= listScrollOffset then
			listScrollOffset = nextOff
			RenderResults()
		end
	end)

	if Engine and Engine.OnUpdate then
		Engine.OnUpdate(function()
			if root:IsShown() then
				SyncControls()
				RenderResults()
			end
		end)
	end

	function root:SetColumnWidths(leftW, sideW)
		leftWidth = tonumber(leftW) or leftWidth
		sideWidth = tonumber(sideW) or sideWidth
		PlaceHeading()
		left:SetWidth(leftWidth)
		columnGap = Theme.Num("gap") or 14
		center:ClearAllPoints()
		center:SetPoint("TOPLEFT", left, "TOPRIGHT", columnGap, 0)
		center:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -sideWidth, 0)
		FitCardButtons()
		LayoutResultColumns()
	end

	function root:SetSideWidth(sideW)
		root:SetColumnWidths(leftWidth, sideW)
	end

	function root:QuickRefresh()
		RenderResults()
	end

	function root:Refresh()
		SyncControls()
		RenderCategories()
		RenderResults()
		if sideChart then
			sideChart:SetItem(selectedItem)
		end
	end

	function root:GetSelectedItem()
		return selectedItem
	end

	-- Offline tests (the QA tester): selects a lot group, or clears the selection with nil (a click on its row does the same).
	function root:SelectItemForTests(group)
		SelectSniperItem(group)
		RenderResults()
	end

	-- Offline tests: expands or collapses one lot group (by its key) without a click on its row.
	function root:SetGroupExpandedForTests(groupKey, expanded)
		expandedGroups[groupKey] = expanded and true or nil
		RenderResults()
	end

	-- Offline tests: expands or collapses the BiS class list without a click on its row.
	function root:SetBisExpandedForTests(expanded)
		bisExpanded = expanded == true
		RenderCategories()
	end

	-- Offline tests: expands or collapses the real subcategories of one category.
	function root:SetCategoryExpandedForTests(catId, expanded)
		if catId == nil then
			return
		end
		if catId == "bis_leveling" then
			bisExpanded = expanded == true
		else
			expandedCats[catId] = expanded and true or nil
		end
		RenderCategories()
	end

	-- The guided tour's zones (UI/Tours/Sniper.lua): a frame, or a list of frames of which the shown ones make the zone.
	tourZones = {
		start = { startBtn, clearBtn, clearIcon, statusTxt, progTrack },
		limits = { pctLabel, pctSel, crowdLabel, crowdSel },
		categories = catsCard,
		results = { colHdr, listBox },
		summary = aside,
		-- The % column header, and the data notices or the empty list that sit over the lots.
		reference = { zHdrs[1], noticeTxt, emptyState.frame },
	}
	tourReveal = {
		-- The % column is the first of the scrolling columns: it comes back into view.
		reference = function()
			if resultHBar then
				resultHBar:SetOffset(0)
			end
		end,
	}

	return root
end

--- Guided tour: the live frames of one zone of the view, read when a step is shown. A frame, or the list of the zone's frames that
--- are shown; nil when the zone is not there (the view is not built yet, or nothing of the zone is shown).
---@param name string
---@return table|nil
function SniperView.TourZone(name)
	local zone = tourZones and tourZones[name] or nil
	if type(zone) == "function" then
		zone = zone()
	end
	if zone == nil then
		return nil
	end
	if zone.IsShown then
		return zone:IsShown() and zone or nil
	end
	local shown = {}
	for i = 1, #zone do
		if zone[i]:IsShown() then
			shown[#shown + 1] = zone[i]
		end
	end
	return #shown > 0 and shown or nil
end

--- Guided tour: brings a zone into view with the view's own horizontal scroll. It changes nothing else.
---@param name string
function SniperView.TourReveal(name)
	local reveal = tourReveal and tourReveal[name] or nil
	if reveal then
		reveal()
	end
end

return SniperView
