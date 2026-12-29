local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- The "Visión general" section of the accounting window (Agio_Accounting): five cards (current gold, net result with its
-- change against the previous period, sales, purchases, expenses), the gold chart of the account, and "Lo que más deja",
-- every item that leaves a gain in the period, the best first. Every figure is read from the ledger through
-- Agio.AccountingWindow for the window's period and character; current gold is read from Agio.Accounting.GetCurrentGold.
-- The section is a view of the Dashboard host (RegisterTab): Refresh redraws it, Subtitle gives its count.

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("accounting_window", {
		kpi_gold = { es = "Oro actual", en = "Current gold" },
		kpi_gold_chars_one = { es = "%d personaje", en = "%d character" },
		kpi_gold_chars_many = { es = "%d personajes", en = "%d characters" },
		kpi_gold_no_data = { es = "sin datos: entra con este personaje", en = "no data: log in with this character" },
		kpi_gold_tip_more = { es = "y %d más", en = "and %d more" },
		kpi_gold_tip_realm = { es = "Solo cuentan los personajes que Agio ha visto en este reino.", en = "Only characters Agio has seen on this realm count." },
		kpi_net = { es = "Ganancia neta", en = "Net result" },
		kpi_sales = { es = "Ventas", en = "Sales" },
		kpi_purchases = { es = "Compras", en = "Purchases" },
		kpi_expenses = { es = "Gastos", en = "Expenses" },
		kpi_expenses_hint = { es = "depósitos, comisiones, reparación", en = "deposits, fees, repairs" },
		chart_empty = { es = "Sin movimientos en este periodo", en = "No movements in this period" },
		kpi_sales_one = { es = "%d venta", en = "%d sale" },
		kpi_sales_many = { es = "%d ventas", en = "%d sales" },
		kpi_purchases_one = { es = "%d compra", en = "%d purchase" },
		kpi_purchases_many = { es = "%d compras", en = "%d purchases" },
		kpi_change_pct = { es = "%d%%", en = "%d%%" },
		kpi_change_vs = { es = " vs. período anterior", en = " vs. previous period" },
		kpi_no_previous = { es = "sin período anterior con datos", en = "no previous period with data" },
		chart_title = { es = "Oro", en = "Gold" },
		chart_account = { es = "Cuenta", en = "Account" },
		chart_character = { es = "Personaje", en = "Character" },
		chart_character_avg = { es = "Media por personaje", en = "Average per character" },
		top_title = { es = "Lo que más deja", en = "What earns the most" },
		top_empty = { es = "Sin ventas en este periodo", en = "No sales in this period" },
		moves_one = { es = "%d movimiento", en = "%d movement" },
		moves_many = { es = "%d movimientos", en = "%d movements" },
	})
end

local function T(key, ...)
	return Agio.Strings.T("accounting_window", key, ...)
end

-- The prototype's uppercase labels (CSS text-transform), accented Spanish letters included: one helper in the theme.
local function Upper(text)
	return Agio.Theme.Text.Upper(text)
end

-- A label in uppercase that follows the language: it is composed again on a change of language.
local function SetUpperLabel(fs, key)
	Agio.Theme.Text.SetComposed(fs, function()
		return Upper(T(key))
	end)
end

-- Paints a legend line in a token colour (the token's own rgb, so the line follows the variation).
local function SetLegendColour(tex, token)
	local c = Agio.Theme.Token(token)
	Agio.Theme.Color(tex, token, c[1], c[2], c[3], c[4] or 1)
end

-- The text colour of an item name (r, g, b): its quality colour, nothing while the client has not cached it.
local function NameRgb(itemKey)
	local quality = itemKey and Agio.ItemInfo and Agio.ItemInfo.Quality(itemKey)
	if quality == nil then
		return nil
	end
	return Agio.Theme.QualityColor(quality)
end

-- The prototype's sizes at 1000 px: the cards (.kpi: 12 px padding, 12 px gap), the two panels of the lower row (1.5 : 1, a
-- 16 px gap), and the rows of "Lo que más deja" (28 px apart, a 6 px bar, a 5 px slim scroll bar).
local CARD_H = 97
-- The prototype's content starts 6 px under the header line of the window (the .hd block).
local SECTION_TOP = 1
local CARD_GAP = 12
local LOWER_GAP = 16
local CHART_SHARE = 1.5 / 2.5
local CHART_LEFT = 16
local CHART_RIGHT = 6
local CHART_BOTTOM = 14
local TOP_ROW_STEP = 28
local TOP_NAME_W = 140
local TOP_GAIN_W = 80
local TOP_BAR_H = 6
local TOP_BAR_W = 5
local TOP_TITLE_H = 26 -- the room of the panel's title above the list
local EMPTY_ICON = 28 -- the prototype's .empty icon (svg.i 28 px)
local LEGEND_LINE_W = 14 -- the prototype's 14 px legend line
local LEGEND_LINE_H = 2
local LEGEND_DASH_W = 3 -- the dashes of the character line: 3 px with 2 px between them
local LEGEND_DASH_GAP = 2
local LEGEND_GAP = 6 -- between a legend text and the line before it
local LEGEND_GAP_SHORT = 6
local PAD_X = 14
local PAD_Y = 12

local Summary = {}
Agio.UI.SummaryTab = Summary

---@class AccountingCard: Frame
---@field label FontString
---@field value FontString
---@field sub FontString
---@field _fullValue string|nil
---@field _shortValue string|nil

-- The empty state of a panel (the prototype's .empty): the chart icon of the section over its text, centred in the panel.
---@class AccountingEmptyBlock: Frame
---@field icon Texture
---@field text FontString

local function NewEmpty(parent, key)
	local Theme = Agio.Theme
	local block = CreateFrame("Frame", nil, parent) --[[@as AccountingEmptyBlock]]
	block:SetAllPoints(parent)
	block.icon = block:CreateTexture(nil, "ARTWORK")
	block.icon:SetSize(EMPTY_ICON, EMPTY_ICON)
	block.icon:SetPoint("BOTTOM", block, "CENTER", 0, 4)
	Theme.Icon(block.icon, "chart", "muted")
	block.text = Theme.CreateText(block, "muted", 11)
	block.text:SetPoint("TOP", block, "CENTER", 0, -4)
	Theme.Text.SetComposed(block.text, function() return T(key) end)
	block:Hide()
	return block
end

-- The bars of "Lo que más deja" grow from the left when their section opens (Agio.Motion, 0.7 s). Otherwise the fill is drawn
-- at its share at once. Either way the fill reads the bar's width at each step, so a resize during the growth ends at the
-- right width. With the animations off, Agio.Motion.Progress ends the growth at once.
local BAR_GROW_DUR = 0.7

local function GrowBar(row, animate)
	local function Fill(share)
		row.barFill:SetWidth(math.max(0, row.bar:GetWidth() * (row._fraction or 0) * share))
	end
	if animate then
		Agio.Motion.Progress(row.bar, BAR_GROW_DUR, Fill)
	else
		Agio.Motion.CancelProgress(row.bar)
		Fill(1)
	end
end

-- One KPI card: a caption, the figure, and a line under it (the change or the count). The card is the shared KPI of
-- Theme.Panels (the prototype's .kpi); its figure takes the window's semibold 22 px role.
local function NewCard(parent)
	local Theme = Agio.Theme
	local card = Theme.Panels.CreateKPI(parent, "", "0") --[[@as AccountingCard]]
	Theme.Text.Apply(card.value, "header", 21)
	card.value:SetWordWrap(false)
	card.sub:SetPoint("RIGHT", card, "RIGHT", -PAD_X, 0)
	card.sub:SetJustifyH("LEFT")
	card.sub:SetWordWrap(true)
	return card
end

-- Fits a money figure inside its KPI card: if the compact string exceeds the card's inner width, fall back to gold only.
local function FitCardValue(card, fullText, shortText)
	card._fullValue = fullText
	card._shortValue = shortText
	card.value:SetText(fullText)
	local cardW = (card.GetWidth and card:GetWidth()) or 0
	local maxW = cardW - 2 * PAD_X
	if shortText and maxW > 0 and card.value.GetStringWidth and (card.value:GetStringWidth() or 0) > maxW then
		card.value:SetText(shortText)
	end
end

local function FormatShortMoney(copper, signed)
	if copper == nil or not Agio.Money or type(Agio.Money.FormatGold) ~= "function" then
		return nil
	end
	local n = tonumber(copper) or 0
	if not signed then
		return Agio.Money.FormatGold(n)
	end
	local g = Agio.Money.ToParts(n)
	if g <= 0 then
		return Agio.AccountingWindow.Money(n, true)
	end
	local positive = n >= 0
	local sign = positive and "+" or "-"
	return Agio.Money.SignColor(positive) .. sign .. Agio.Money.FormatGold(n) .. "|r"
end

local function SetCardMoney(card, copper, signed)
	local fullText = Agio.AccountingWindow.Money(copper, signed)
	local shortText = FormatShortMoney(copper, signed) or fullText
	FitCardValue(card, fullText, shortText)
end

local GOLD_TIP_MAX_ROWS = 10

---@class AccountingTopRow: Frame
---@field name FontString
---@field gain FontString
---@field bar Frame
---@field barFill Texture
---@field track Texture
---@field _fraction number|nil the bar's share of the best gain
---@field _itemKey string|nil the item the row shows (its tooltip)

-- One row of "Lo que más deja": the item name (cut with an ellipsis in its column, the full name in the item tooltip), a bar
-- as long as its gain against the best one, and the gain. The rows are pooled: a row takes the item of its place on each draw.
local function NewTopRow(parent)
	local Theme = Agio.Theme
	local row = CreateFrame("Frame", nil, parent)
	---@cast row AccountingTopRow
	row:SetHeight(TOP_ROW_STEP)
	row:EnableMouse(true)
	row.name = Theme.CreateText(row, "cell")
	row.name:SetPoint("LEFT", row, "LEFT", 0, 0)
	row.name:SetWidth(TOP_NAME_W)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)
	row.gain = Theme.CreateText(row, "cell")
	row.gain:SetPoint("RIGHT", row, "RIGHT", 0, 0)
	row.gain:SetWidth(TOP_GAIN_W)
	row.gain:SetJustifyH("RIGHT")
	row.bar = CreateFrame("Frame", nil, row)
	row.bar:SetPoint("LEFT", row.name, "RIGHT", 8, 0)
	row.bar:SetPoint("RIGHT", row.gain, "LEFT", -8, 0)
	row.bar:SetHeight(TOP_BAR_H)
	-- The track (the prototype's .bar: the hover fill), then the fill of the gain (the accent, as the prototype's .bar b).
	row.track = row.bar:CreateTexture(nil, "BACKGROUND")
	row.track:SetAllPoints(row.bar)
	local trackTok = Theme.Token("hover")
	Theme.Color(row.track, "fill", trackTok.r, trackTok.g, trackTok.b, trackTok.a)
	row.barFill = row.bar:CreateTexture(nil, "ARTWORK")
	row.barFill:SetPoint("TOPLEFT", row.bar, "TOPLEFT", 0, 0)
	row.barFill:SetPoint("BOTTOMLEFT", row.bar, "BOTTOMLEFT", 0, 0)
	local acc = Theme.Token("acc")
	Theme.Color(row.barFill, "acc", acc[1], acc[2], acc[3], 1)
	-- The fill is a share of the bar's width, so it follows the width at every layout.
	row.bar:SetScript("OnSizeChanged", function(_, w)
		row.barFill:SetWidth(math.max(0, w * (row._fraction or 0)))
	end)
	-- The item tooltip, as the other item lists of the addon show it (Agio.Kit.ShowItemTooltip).
	row:SetScript("OnEnter", function(self)
		local id = self._itemKey and Agio.ItemKey and Agio.ItemKey.ToID(self._itemKey)
		if id and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
			Agio.Kit.ShowItemTooltip(self, { itemID = id })
		end
	end)
	row:SetScript("OnLeave", function()
		if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
			Agio.Kit.HideItemTooltip()
		end
	end)
	return row
end

-- The text of a value-axis label of the gold chart: the gold of a copper value, in thousands from 1000 g ("100k", "50k"), as the
-- prototype's oroCard. Copper is the unit of the series.
local function GoldAxisText(copper)
	local gold = (tonumber(copper) or 0) / 10000
	if gold >= 1000 then
		return string.format("%gk", gold / 1000)
	end
	return string.format("%dg", math.floor(gold + 0.5))
end

-- The change of the net result against the previous period, as the card's line: the text, and the direction ("up" or
-- "down", nil without a previous period). The direction is an arrow icon (SetChangeArrow): the card's font has no arrow glyph.
local function ChangeText(figures)
	local net = figures.totals.net
	local prev = figures.previous.net
	if prev <= 0 then
		return T("kpi_no_previous"), nil
	end
	local pct = math.floor(((net - prev) / prev) * 100 + (net >= prev and 0.5 or -0.5))
	local positive = pct >= 0
	local amount = T("kpi_change_pct", math.abs(pct))
	-- The percentage takes the sign's colour (the prototype's .g and .b), the rest of the line the card's text colour.
	return Agio.Money.SignColor(positive) .. amount .. "|r" .. T("kpi_change_vs"), positive and "up" or "down"
end

local CHANGE_ARROW = 8 -- the arrow icon of the change line, in pixels
local CHANGE_GAP = 4 -- from the arrow to the line
local CHANGE_SUB_Y = -9 -- the line's offset from the figure's box (the same as Theme.Panels' KPI line)

--- The arrow of a card's change line, before the line ("up", "down"), or none (dir nil: the line keeps its place). The line
--- is anchored after the arrow. Both anchors are set here, from the card's figure, so no anchor is read back.
---@param card table
---@param dir string|nil
local function SetChangeArrow(card, dir)
	if not card.changeArrow then
		card.changeArrow = card:CreateTexture(nil, "OVERLAY")
		card.changeArrow:SetSize(CHANGE_ARROW, CHANGE_ARROW)
	end
	local arrow = card.changeArrow
	local indent = dir and (CHANGE_ARROW + CHANGE_GAP) or 0
	card.sub:ClearAllPoints()
	card.sub:SetPoint("TOPLEFT", card.value, "BOTTOMLEFT", indent, CHANGE_SUB_Y)
	card.sub:SetPoint("RIGHT", card, "RIGHT", -PAD_X, 0)
	if dir then
		Agio.Theme.Icons.Bind(arrow, dir == "up" and "up" or "down", dir == "up" and "good" or "bad")
		arrow:ClearAllPoints()
		arrow:SetPoint("TOPLEFT", card.value, "BOTTOMLEFT", 0, CHANGE_SUB_Y - 2)
		arrow:Show()
	else
		arrow:Hide()
	end
end

local function CountText(n, one, many)
	if n == 1 then
		return T(one, n)
	end
	return T(many, n)
end

--- Creates the section in `host`. `ctx` is the host's context: getPeriod(), getCharacter().
---@param host Frame
---@param ctx table
---@return table view
function Summary.Create(host, ctx)
	local Theme = Agio.Theme
	local view = { _figures = nil }

	local kpiRow = CreateFrame("Frame", nil, host)
	kpiRow:SetPoint("TOPLEFT", host, "TOPLEFT", 0, -SECTION_TOP)
	kpiRow:SetPoint("TOPRIGHT", host, "TOPRIGHT", 0, -SECTION_TOP)
	kpiRow:SetHeight(CARD_H)

	local cards = {}
	for i = 1, 5 do
		cards[i] = NewCard(kpiRow)
	end
	-- The five cards share the row: each takes a fifth of its width, CARD_GAP apart.
	local function LayoutCards()
		local w = (kpiRow:GetWidth() - 4 * CARD_GAP) / 5
		for i = 1, 5 do
			cards[i]:ClearAllPoints()
			cards[i]:SetPoint("TOPLEFT", kpiRow, "TOPLEFT", (i - 1) * (w + CARD_GAP), 0)
			cards[i]:SetSize(math.max(1, w), CARD_H)
			if cards[i]._fullValue then
				FitCardValue(cards[i], cards[i]._fullValue, cards[i]._shortValue)
			end
		end
	end
	kpiRow:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(kpiRow, "summary.cards", LayoutCards)
	end)

	-- Tooltip of the current gold card: exact money, and for "all" up to 10 characters sorted largest first plus the realm note.
	local goldCard = cards[1]
	goldCard:EnableMouse(true)
	goldCard:SetScript("OnEnter", function(self)
		local Tooltip = Agio.Theme and Agio.Theme.Tooltip
		if not Tooltip or type(Tooltip.ShowLines) ~= "function" then
			return
		end
		local charKey = ctx.getCharacter()
		local all = charKey == nil or charKey == "" or charKey == "all"
		local info = Agio.Accounting.GetCurrentGold(charKey)
		local lines = { T("kpi_gold") }
		if all then
			lines[#lines + 1] = Agio.Money.Format(info.copper or 0)
			local breakdown = type(Agio.Accounting.GetGoldBreakdown) == "function" and Agio.Accounting.GetGoldBreakdown() or {}
			local shown = math.min(#breakdown, GOLD_TIP_MAX_ROWS)
			for i = 1, shown do
				local entry = breakdown[i]
				lines[#lines + 1] = string.format("%s: %s", entry.name, Agio.Money.Format(entry.copper))
			end
			if #breakdown > GOLD_TIP_MAX_ROWS then
				lines[#lines + 1] = T("kpi_gold_tip_more", #breakdown - GOLD_TIP_MAX_ROWS)
			end
			lines[#lines + 1] = T("kpi_gold_tip_realm")
		elseif info.copper == nil then
			lines[#lines + 1] = T("kpi_gold_no_data")
		else
			lines[#lines + 1] = Agio.Money.Format(info.copper)
		end
		Tooltip.ShowLines(self, lines, "ANCHOR_TOP")
	end)
	goldCard:SetScript("OnLeave", function()
		if Agio.Theme and Agio.Theme.Tooltip and type(Agio.Theme.Tooltip.Hide) == "function" then
			Agio.Theme.Tooltip.Hide()
		end
	end)

	local lower = CreateFrame("Frame", nil, host)
	lower:SetPoint("TOPLEFT", kpiRow, "BOTTOMLEFT", 0, -LOWER_GAP)
	lower:SetPoint("BOTTOMRIGHT", host, "BOTTOMRIGHT", 0, 0)

	-- The gold chart (left): the account gold over the period, from the store's daily records.
	local chartPanel = CreateFrame("Frame", nil, lower)
	chartPanel:SetPoint("TOPLEFT", lower, "TOPLEFT", 0, 0)
	chartPanel:SetPoint("BOTTOMLEFT", lower, "BOTTOMLEFT", 0, 0)
	Theme.Paint(chartPanel, "panel")
	local chartTitle = Theme.CreateText(chartPanel, "colhead")
	chartTitle:SetPoint("TOPLEFT", chartPanel, "TOPLEFT", PAD_X, -PAD_Y)
	SetUpperLabel(chartTitle, "chart_title")
	-- The legend (the prototype's .m line): the account as a solid accent line, the character as a dashed line, right to left.
	local characterText = Theme.CreateText(chartPanel, "muted", 11)
	characterText:SetPoint("TOPRIGHT", chartPanel, "TOPRIGHT", -PAD_X, -PAD_Y)
	Theme.Text.SetComposed(characterText, function() return T("chart_character") end)
	local dashes = {}
	for i = 3, 1, -1 do
		dashes[i] = chartPanel:CreateTexture(nil, "ARTWORK")
		dashes[i]:SetSize(LEGEND_DASH_W, LEGEND_LINE_H)
		if i == 3 then
			dashes[i]:SetPoint("RIGHT", characterText, "LEFT", -LEGEND_GAP, 0)
		else
			dashes[i]:SetPoint("RIGHT", dashes[i + 1], "LEFT", -LEGEND_DASH_GAP, 0)
		end
		SetLegendColour(dashes[i], "dim")
	end
	local accountText = Theme.CreateText(chartPanel, "muted", 11)
	accountText:SetPoint("RIGHT", dashes[1], "LEFT", -LEGEND_GAP, 0)
	Theme.Text.SetComposed(accountText, function() return T("chart_account") end)
	local accountLine = chartPanel:CreateTexture(nil, "ARTWORK")
	accountLine:SetSize(LEGEND_LINE_W, LEGEND_LINE_H)
	accountLine:SetPoint("RIGHT", accountText, "LEFT", -LEGEND_GAP_SHORT, 0)
	SetLegendColour(accountLine, "acc")
	-- With no movement in the period the panel shows its empty state instead of the title, the legend and the chart.
	local chartEmpty = NewEmpty(chartPanel, "chart_empty")
	local chartParts = { chartTitle, characterText, accountText, accountLine, dashes[1], dashes[2], dashes[3] }
	local chart = Agio.UI.ChartWidget.Create(chartPanel, {
		frame = false,
		axisLabels = "all",
		area = true,
		yLabels = true,
		yFormat = GoldAxisText,
	})
	-- The plot sits where the prototype's oroCard puts it: 16 px from the panel's left (the axis labels take the room
	-- before it), and the x labels 14 px above the panel's bottom.
	chart:SetPoint("TOPLEFT", chartPanel, "TOPLEFT", CHART_LEFT, -30)
	chart:SetPoint("BOTTOMRIGHT", chartPanel, "BOTTOMRIGHT", -CHART_RIGHT, CHART_BOTTOM)
	-- The chart takes 1.5 parts of the 2.5 of the row (the prototype's grid), the top panel the rest.
	lower:SetScript("OnSizeChanged", function(self, w)
		local width = w or (self and self:GetWidth()) or 0
		chartPanel:SetWidth(math.max(1, (width - LOWER_GAP) * CHART_SHARE))
	end)

	-- "Lo que más deja" (right): every item of the period with a gain, the best first, as many rows as the panel holds.
	local topPanel = CreateFrame("Frame", nil, lower)
	topPanel:SetPoint("TOPLEFT", chartPanel, "TOPRIGHT", LOWER_GAP, 0)
	topPanel:SetPoint("BOTTOMRIGHT", lower, "BOTTOMRIGHT", 0, 0)
	Theme.Paint(topPanel, "panel")
	local topTitle = Theme.CreateText(topPanel, "colhead")
	topTitle:SetPoint("TOPLEFT", topPanel, "TOPLEFT", PAD_X, -PAD_Y)
	SetUpperLabel(topTitle, "top_title")
	local topEmpty = NewEmpty(topPanel, "top_empty")

	-- The list below the title, above the panel's bottom padding. It clips what it draws, so no row shows over the title or
	-- outside the panel. The slim scroll bar sits in the right padding, over no row: it takes no room from the rows.
	local topList = CreateFrame("Frame", nil, topPanel)
	topList:SetPoint("TOPLEFT", topPanel, "TOPLEFT", 0, -(PAD_Y + TOP_TITLE_H))
	topList:SetPoint("BOTTOMRIGHT", topPanel, "BOTTOMRIGHT", 0, PAD_Y)
	topList:SetClipsChildren(true)
	topList:EnableMouseWheel(true)

	local topRows = {} -- the pool: the rows in view, in order from the top
	local topFigures = nil -- the figures of the last refresh (the rows of the list)
	local topIdentity = nil -- the period and character the list shows; a new one starts at the top
	local topBar ---@type AgioSlimScrollBar the slim scroll bar (declared before DrawTop, which it calls)
	local growPending = false -- the section just opened: the first draw with rows grows the bars

	-- Draws the rows in view at the bar's offset. Only those rows are touched: a row takes the item of its place, its name, its
	-- colour (the quality colour, or the neutral text colour when the client has not cached the item) and its bar.
	local function DrawTop(animate)
		local top = topFigures and topFigures.top or {}
		local count = #top
		local best = (top[1] and top[1].gain) or 1
		local offset = topBar:GetOffset()
		local viewH = topList:GetHeight() or 0
		-- The rows that reach into the list: the first one at the offset, through the last one that starts above its bottom.
		local first = math.max(1, math.floor(offset / TOP_ROW_STEP) + 1)
		local last = math.min(count, math.ceil((offset + viewH) / TOP_ROW_STEP))
		local grow = animate == true
		if growPending and host:IsShown() and last >= first then
			grow = true
			growPending = false
		end
		local n = 0
		for idx = first, last do
			n = n + 1
			local row = topRows[n]
			if not row then
				row = NewTopRow(topList)
				topRows[n] = row
			end
			local item = top[idx]
			local y = offset - (idx - 1) * TOP_ROW_STEP
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", topList, "TOPLEFT", PAD_X, y)
			row:SetPoint("TOPRIGHT", topList, "TOPRIGHT", -PAD_X, y)
			row._itemKey = item.itemKey
			Theme.FitText(row.name, item.name or "", TOP_NAME_W)
			local r, g, b = NameRgb(item.itemKey)
			if r == nil then
				local neutral = Theme.Token("text")
				r, g, b = neutral[1], neutral[2], neutral[3]
			end
			Theme.SetTextColor(row.name, r, g, b, 1)
			row.gain:SetText(Agio.AccountingWindow.Money(item.gain, true))
			local fraction = math.max(0.04, item.gain / best)
			local moved = row._fraction ~= fraction
			row._fraction = fraction
			if grow or moved then
				GrowBar(row, grow)
			end
			row:Show()
		end
		for k = n + 1, #topRows do
			topRows[k]:Hide()
		end
	end

	topBar = Agio.Kit.CreateSlimScrollBar(topList, {
		width = TOP_BAR_W,
		onScroll = function()
			DrawTop(false)
		end,
	}) --[[@as AgioSlimScrollBar]]
	topBar:SetPoint("TOPRIGHT", topList, "TOPRIGHT", 0, 0)
	topBar:SetPoint("BOTTOMRIGHT", topList, "BOTTOMRIGHT", 0, 0)

	-- A resize shows the right number of rows and a valid offset: the range follows the list's height.
	local function Relayout()
		local count = topFigures and #topFigures.top or 0
		topBar:SetRange(count * TOP_ROW_STEP, topList:GetHeight() or 0)
		DrawTop(false)
	end
	topList:SetScript("OnSizeChanged", function()
		Theme.Window.Resized(topList, "summary.top", Relayout)
	end)
	-- The wheel moves one row a step; the bar takes the offset, clamps it and redraws.
	topList:SetScript("OnMouseWheel", function(_, delta)
		topBar:SetOffset(topBar:GetOffset() - delta * TOP_ROW_STEP)
	end)

	local function RefreshGoldCard()
		local charKey = ctx.getCharacter()
		local all = charKey == nil or charKey == "" or charKey == "all"
		local info = Agio.Accounting.GetCurrentGold(charKey)
		SetUpperLabel(cards[1].label, "kpi_gold")
		if not all and info.copper == nil then
			FitCardValue(cards[1], "—", nil)
			cards[1].sub:SetText(T("kpi_gold_no_data"))
			return
		end
		SetCardMoney(cards[1], info.copper or 0, false)
		if all then
			cards[1].sub:SetText(CountText(info.characters or 0, "kpi_gold_chars_one", "kpi_gold_chars_many"))
		else
			cards[1].sub:SetText("")
		end
	end

	local function RefreshCards(figures)
		local tot = figures.totals
		RefreshGoldCard()
		SetUpperLabel(cards[2].label, "kpi_net")
		SetCardMoney(cards[2], tot.net, true)
		local change, dir = ChangeText(figures)
		cards[2].sub:SetText(change)
		SetChangeArrow(cards[2], dir)
		SetUpperLabel(cards[3].label, "kpi_sales")
		SetCardMoney(cards[3], tot.sales, false)
		cards[3].sub:SetText(CountText(tot.nSales, "kpi_sales_one", "kpi_sales_many"))
		SetUpperLabel(cards[4].label, "kpi_purchases")
		SetCardMoney(cards[4], tot.purchases, false)
		cards[4].sub:SetText(CountText(tot.nPurchases, "kpi_purchases_one", "kpi_purchases_many"))
		SetUpperLabel(cards[5].label, "kpi_expenses")
		SetCardMoney(cards[5], tot.expenses, false)
		cards[5].sub:SetText(T("kpi_expenses_hint"))
	end

	if Agio.Events and type(Agio.Events.On) == "function" then
		Agio.Events.On(Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.ACCOUNTING_UPDATED or "ACCOUNTING_UPDATED", function()
			if host:IsShown() then
				RefreshGoldCard()
			end
		end)
	end

	-- The section opening (its host shows) grows the bars: the next draw with rows, while the host is shown, animates them.
	host:HookScript("OnShow", function()
		growPending = true
		DrawTop(false)
	end)

	-- The list of a refresh: a new period or character starts at the top; a price or ledger refresh keeps the position.
	local function RefreshTop(figures, identity)
		topFigures = figures
		topEmpty:SetShown(#figures.top == 0)
		if identity ~= topIdentity then
			topIdentity = identity
			topBar:SetOffset(0, true)
		end
		topBar:SetRange(#figures.top * TOP_ROW_STEP, topList:GetHeight() or 0)
		DrawTop(false)
	end

	--- Redraws the section for the window's period and character.
	function view.Refresh()
		local period, char = ctx.getPeriod(), ctx.getCharacter()
		local figures = Agio.AccountingWindow.Build(Agio.Accounting.Store(), {
			period = period,
			char = char,
		})
		view._figures = figures
		RefreshCards(figures)
		-- The list starts at the top for the period and character the player picked (not the normalised figures' key).
		RefreshTop(figures, tostring(period) .. "|" .. tostring(char))
		-- No movement in the period: the gold panel shows its empty state (the prototype's oroCard is replaced by it).
		local none = #figures.rows == 0
		for i = 1, #chartParts do
			chartParts[i]:SetShown(not none)
		end
		chart:SetShown(not none)
		chartEmpty:SetShown(none)
		local charKey = ctx.getCharacter()
		local all = charKey == nil or charKey == "all"
		chart:SetData(Agio.Accounting.GetGoldSeries(figures.period.key, nil, nil, charKey),
			(figures.period.key == "1D") and 1 or 2, {
				characterLabelKey = all and "chart_character_avg" or "chart_character",
				identity = tostring(figures.period.key) .. "|" .. tostring(charKey),
			})
	end

	-- The zones the guided tour lights (Agio.Tour): the five cards, the gold chart panel and "Lo que más deja".
	view.tourParts = { kpis = cards, chart = chartPanel, top = topPanel }

	--- The count of the window's subtitle: the movements of the period.
	---@return string|nil
	function view.Subtitle()
		local f = view._figures
		if not f then
			return nil
		end
		return CountText(#f.rows, "moves_one", "moves_many")
	end

	return view
end
