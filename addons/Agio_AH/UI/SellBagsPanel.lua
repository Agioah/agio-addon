-- SellBagsPanel: the left column of the Sell tab: the sellable bags list box, the hidden-items controls (toggle,
-- back) and the undo banner. It builds the widgets and lays them out; which rows to show, the selection and the
-- posting stay in SellView, which talks to this panel through the shared table `S` (S.ShowHidden(), S.LastHidden())
-- and receives the panel as `N` (widgets and layout functions).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

Agio.Strings.Register("ahsellbags", {
	header_hidden = { es = "IGNORADOS EN VENTA", en = "IGNORED FROM SALE" },
	hidden_count = { es = "Ver ignorados", en = "View ignored" },
	back = { es = "Volver", en = "Back" },
	undo = { es = "Deshacer", en = "Undo" },
	hidden_item = { es = "Ocultado: %s", en = "Hidden: %s" },
})

local function T(key, ...)
	return Agio.Strings.T("ahsellbags", key, ...)
end

-- The Sell column (`.pn.sl-side`): the same left container as Buy and Sniper, 262 px wide and starting under the
-- view's heading (Theme.Heading); its bottom is the view's bottom edge (the window's content padding is in the body).
local GEOMETRY = { left = 0, bottom = 0, width = 262 }
-- The tools row: 7 px, a 28 px eye button (the same size as the row eyes), 7 px, then the rule under it (42 px, the
-- list starts under the rule).
local TOOLS_H = 42
local UNDO_H = 41 -- the banner: its top rule, 8 px, a 24 px button, 8 px
local ROW_EYE = 28 -- the eye button of a bag row (SellView)
local ICON_GAP = 4 -- the gap between the header icon buttons (matches BuyNavPanel)
local REFRESH_BUSY_ALPHA = 0.35 -- dimmed while a price refresh runs (matches BuyNavPanel)

---@class TWSellBagsPanel
local SellBagsPanel = {}
Agio.UI.SellBagsPanel = SellBagsPanel
SellBagsPanel.GEOMETRY = GEOMETRY

---@param root Frame the Sell view frame
---@param S table shared state accessors (see the header)
---@return table N the panel: widgets and layout functions
function SellBagsPanel.Create(root, S)
	local Theme = Agio.Theme
	local N = {}

	-- Left: the sellable bags panel, the prototype's `.sl-side` column.
	N.left = CreateFrame("Frame", nil, root)
	N.left:SetWidth(GEOMETRY.width)
	function N.Place()
		N.left:ClearAllPoints()
		N.left:SetPoint("TOPLEFT", root, "TOPLEFT", GEOMETRY.left, -Theme.Heading.Metrics().height)
		N.left:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", GEOMETRY.left, GEOMETRY.bottom)
	end
	N.Place()
	Theme.Paint(N.left, "panel")

	-- The header of the hidden view ("OCULTOS EN VENTA"), in the tools row.
	local leftHdr = Theme.CreateText(N.left, "section", 10)
	leftHdr:SetPoint("LEFT", N.left, "TOPLEFT", 10, -TOOLS_H / 2)
	leftHdr:SetText("")

	-- The order button for the bags list (Manual, Nombre, Precio, % del mercado).
	local ORDER_CHEV = 11
	local ORDER_GAP = 4
	local orderKey, orderDir = "", nil
	local orderBtn = CreateFrame("Button", nil, N.left)
	---@cast orderBtn AgioBuyOrderButton
	N.orderBtn = orderBtn
	orderBtn:SetHeight(20)
	orderBtn:SetPoint("LEFT", N.left, "TOPLEFT", 10, -TOOLS_H / 2)
	orderBtn:RegisterForClicks("LeftButtonUp")
	orderBtn._label = Theme.CreateText(orderBtn, "header", "dim")
	orderBtn._label:SetPoint("LEFT", orderBtn, "LEFT", 0, 0)
	orderBtn._label:SetJustifyH("LEFT")
	orderBtn._label:SetWordWrap(false)
	orderBtn._chev = orderBtn:CreateTexture(nil, "ARTWORK")
	orderBtn._chev:SetSize(ORDER_CHEV, ORDER_CHEV)
	orderBtn._chev:SetPoint("RIGHT", orderBtn, "RIGHT", 0, 0)
	Agio.Theme.Icons.Bind(orderBtn._chev, "chevron_down", "muted")

	local function SetOrderText()
		orderBtn._label:SetText(Agio.MODULES.ItemListSort.OrderText(orderKey))
		if orderKey == "" then
			Agio.Theme.Icons.Bind(orderBtn._chev, "chevron_down", "muted")
		else
			Agio.Theme.Icons.Bind(orderBtn._chev, orderDir == "desc" and "down" or "up", "muted")
		end
		local room = (N.left:GetWidth() or GEOMETRY.width) - 10 - 10 - ROW_EYE - ICON_GAP - ROW_EYE - 6
		local maxLabelW = math.max(24, room - ORDER_GAP - ORDER_CHEV)
		local labelW = math.min(Theme.MeasureText(orderBtn._label, 120), maxLabelW)
		orderBtn:SetWidth(labelW + ORDER_GAP + ORDER_CHEV)
	end

	local function OpenOrderMenu()
		local items = { { header = Agio.Strings.T("ahorder", "order_header") } }
		local keys = Agio.MODULES.ItemListSort.ORDERS
		for i = 1, #keys do
			local key = keys[i]
			local active = orderKey == key
			items[#items + 1] = {
				label = Agio.MODULES.ItemListSort.OrderText(key),
				active = active,
				afterIcon = (active and key ~= "") and (orderDir == "desc" and "down" or "up") or nil,
				onClick = function()
					if S.SetSellOrder then
						S.SetSellOrder(key)
					end
				end,
			}
		end
		Theme.Menu.Show(orderBtn, items)
	end

	orderBtn:SetScript("OnClick", OpenOrderMenu)
	SetOrderText()

	function N.SyncSellOrder(key, dir)
		orderKey = type(key) == "string" and key or ""
		orderDir = Agio.MODULES.ItemListSort.ValidDir(orderKey, dir)
		SetOrderText()
	end

	-- The rule under the tools row.
	local toolsRule = N.left:CreateTexture(nil, "ARTWORK")
	toolsRule:SetHeight(1)
	toolsRule:SetPoint("TOPLEFT", N.left, "TOPLEFT", 0, -TOOLS_H)
	toolsRule:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", 0, -TOOLS_H)
	Agio.Theme.Color(toolsRule, "rule", 1, 1, 1, 1)

	-- The hidden-items control of the Sell list (prototype ah-sell.js): the eye-off icon alone. A click opens the hidden
	-- list. It is the same eye button as the bag rows and sits in the same right column, so the eyes line up.
	N.hiddenToggleBtn = Agio.Kit.CreateIgnoreButton(N.left, ROW_EYE, T("hidden_count"), nil, {
		iconName = "eyeoff", iconSize = 16, restAlpha = 0.6,
	})
	N.hiddenToggleBtn:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", -10, -(TOOLS_H - ROW_EYE) / 2)
	-- The hidden view's tools row: the back control is the open eye icon alone (no restore all), at the right of the
	-- header.
	local hiddenBar = CreateFrame("Frame", nil, N.left)
	hiddenBar:SetHeight(TOOLS_H)
	hiddenBar:SetPoint("TOPLEFT", N.left, "TOPLEFT", 0, 0)
	hiddenBar:SetPoint("TOPRIGHT", N.left, "TOPRIGHT", 0, 0)
	hiddenBar:Hide()

	N.backFromHiddenBtn = Agio.Kit.CreateIgnoreButton(hiddenBar, ROW_EYE, T("back"), nil, { iconName = "eye", iconSize = 16, restAlpha = 0.8 })
	N.backFromHiddenBtn:SetPoint("RIGHT", hiddenBar, "RIGHT", -10, 0)
	-- The refresh of the bag list's prices: the same icon-only control as the Buy tab, directly left of the hidden icon.
	-- Created after the two eye controls so the existing creation order stays unchanged.
	N.refreshBtn = Agio.Kit.CreateIgnoreButton(N.left, ROW_EYE, Agio.Strings.T("ahnav", "refresh_tip"), nil, {
		iconName = "refresh", iconSize = 16, restAlpha = 0.7,
	})
	N.refreshBtn:SetPoint("RIGHT", N.hiddenToggleBtn, "LEFT", -ICON_GAP, 0)
	-- While a refresh runs the icon is dimmed (a second click stops it).
	function N.SetRefreshBusy(busy)
		N.refreshBtn:SetAlpha(busy and REFRESH_BUSY_ALPHA or 1)
	end
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(SetOrderText)
	end
	if N.left.HookScript then
		N.left:HookScript("OnSizeChanged", SetOrderText)
	end
	local function PaintBackIcon()
		Theme.Color(N.backFromHiddenBtn._icon, "accent")
	end
	PaintBackIcon()
	if Theme.OnChange then
		Theme.OnChange(PaintBackIcon)
	end

	-- The undo banner: the prototype's `.sl-undo`, a warn tint with a rule on top, at the column's bottom.
	local undoBanner = CreateFrame("Frame", nil, N.left)
	undoBanner:SetHeight(UNDO_H)
	undoBanner:SetPoint("BOTTOMLEFT", N.left, "BOTTOMLEFT", 0, 0)
	undoBanner:SetPoint("BOTTOMRIGHT", N.left, "BOTTOMRIGHT", 0, 0)
	local undoBg = undoBanner:CreateTexture(nil, "BACKGROUND", nil, -1)
	undoBg:SetAllPoints()
	local warn = Theme.Token("warn")
	Agio.Theme.Color(undoBg, "fill", warn[1], warn[2], warn[3], 0.13)
	local undoRule = undoBanner:CreateTexture(nil, "OVERLAY")
	undoRule:SetHeight(1)
	undoRule:SetPoint("TOPLEFT", undoBanner, "TOPLEFT", 0, 0)
	undoRule:SetPoint("TOPRIGHT", undoBanner, "TOPRIGHT", 0, 0)
	Agio.Theme.Color(undoRule, "rule", 1, 1, 1, 1)
	N.undoBtn = Theme.Button.Create(undoBanner, { text = T("undo"), width = 62, height = 24 })
	N.undoBtn:SetPoint("RIGHT", undoBanner, "RIGHT", -8, -1)
	local undoLbl = Theme.CreateText(undoBanner, "warn", 11)
	undoLbl:SetPoint("LEFT", undoBanner, "LEFT", 8, -1)
	undoLbl:SetPoint("RIGHT", N.undoBtn, "LEFT", -6, 0)
	undoLbl:SetJustifyH("LEFT")
	undoLbl:SetWordWrap(false)
	undoBanner:Hide()

	-- The bags list: no box of its own, the rows sit on the column (the 1 px border of the column is outside it).
	N.bagsBox = CreateFrame("Frame", nil, N.left)
	N.bagsBox:SetClipsChildren(true)
	N.bagsBox:EnableMouseWheel(true)
	-- The bags are a list: one panel, the prototype's .sl-row list (its rows are the table rows).
	Theme.Paint(N.bagsBox, "panel")

	-- The empty state of the bags (the prototype's .empty), shown by SellView when there is nothing to list.
	N.bagsEmpty = Agio.UI.OfferGrid.CreateListEmpty(N.bagsBox)

	local function LayoutBagsBox()
		N.bagsBox:ClearAllPoints()
		local botY = (not S.ShowHidden() and undoBanner:IsShown()) and UNDO_H or 1
		N.bagsBox:SetPoint("TOPLEFT", N.left, "TOPLEFT", 1, -(TOOLS_H + 2))
		N.bagsBox:SetPoint("BOTTOMRIGHT", N.left, "BOTTOMRIGHT", -1, botY)
	end

	function N.UpdateHiddenControls()
		local hiddenList = (Agio.Config and Agio.Config.GetHiddenSellItems and Agio.Config.GetHiddenSellItems()) or {}
		N.hiddenToggleBtn:SetShown(not S.ShowHidden())
		N.refreshBtn:SetShown(not S.ShowHidden())
		N.orderBtn:SetShown(not S.ShowHidden())
		hiddenBar:SetShown(S.ShowHidden())
		leftHdr:SetText(S.ShowHidden() and T("header_hidden") or "")
		if S.ShowHidden() then
			undoBanner:Hide()
		elseif S.LastHidden() then
			undoLbl:SetText(T("hidden_item", tostring(S.LastHidden().name or "")))
			undoBanner:Show()
		else
			undoBanner:Hide()
		end
		LayoutBagsBox()
		return hiddenList
	end

	return N
end

return SellBagsPanel
