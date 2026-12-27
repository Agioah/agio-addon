local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- Agio.UI.AccountingItemDetail: the aside of the accounting sections Movimientos and Objetos. It shows one item of the
-- period: its icon and name, the period, six figures, the sale prices as a small chart, and two actions ("Buscar en la
-- Subasta" and "Ver sus movimientos"). With no item it shows the empty text of its section.

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("accounting_window", {
		detail_sold = { es = "Vendidos", en = "Sold" },
		detail_avg_sale = { es = "Precio prom. venta", en = "Average sale price" },
		detail_bought = { es = "Comprados", en = "Bought" },
		detail_avg_buy = { es = "Precio prom. compra", en = "Average purchase price" },
		detail_gain = { es = "Ganancia", en = "Gain" },
		detail_expired = { es = "Vencidas", en = "Expired" },
		detail_price_caption = { es = "Precio de venta, %s", en = "Sale price, %s" },
		detail_find = { es = "Buscar en la Subasta", en = "Search in the Auction House" },
		detail_moves = { es = "Ver sus movimientos", en = "See its movements" },
		detail_find_closed = { es = "Abre la casa de subastas para buscar «%s».", en = "Open the auction house to search «%s»." },
		empty_moves = { es = "Selecciona un movimiento de la tabla", en = "Select a movement in the table" },
		empty_moves_no_item = { es = "Este movimiento no es de un objeto", en = "This movement is not of an item" },
		empty_items = { es = "Selecciona un objeto de la tabla", en = "Select an item in the table" },
	})
end

local ICON = 40 -- the prototype's .ico.lg2 header icon
local ICON_GAP = 7 -- to the text box: the prototype's 8 px gap less the ring
local ICON_RING = 1 -- the 1 px border of the icon, in the item's quality colour (the prototype's currentColor border)
local ROW_STEP = 25 -- the prototype's .kv row spacing
local ROW_TOP = 96 -- the first stat, under the period and the first rule
local RULE_TOP = 77 -- the rule under the header
local RULE_BOTTOM = 250 -- the rule under the stats
local CHART_TOP = 270
local CHART_H = 36
local BUTTON_H = 30
local BUTTON_W = 200
local BUTTON_ICON = 14
local BUTTON_ICON_GAP = 6

local Detail = {}
Agio.UI.AccountingItemDetail = Detail

local function Text(key, ...)
	return Agio.Strings.T("accounting_window", key, ...)
end

-- Lower case of a text, the accented Spanish capitals included (the caption reads "últimos 7 días", as the prototype).
local LOWER_UTF8 = {
	["\195\129"] = "\195\161", ["\195\137"] = "\195\169", ["\195\141"] = "\195\173",
	["\195\147"] = "\195\179", ["\195\154"] = "\195\186", ["\195\145"] = "\195\177",
}
local function Lower(text)
	local s = string.lower(tostring(text or ""))
	return (s:gsub("\195[\128-\191]", LOWER_UTF8))
end

-- The 1 px border of the icon: four edges just outside the icon, in one colour (the item's quality colour).
local function NewRing(body, icon)
	local ring = {}
	local function Edge()
		local tex = body:CreateTexture(nil, "ARTWORK")
		return tex
	end
	ring.top, ring.bottom, ring.left, ring.right = Edge(), Edge(), Edge(), Edge()
	ring.top:SetPoint("TOPLEFT", icon, "TOPLEFT", -ICON_RING, ICON_RING)
	ring.top:SetPoint("TOPRIGHT", icon, "TOPRIGHT", ICON_RING, ICON_RING)
	ring.top:SetHeight(ICON_RING)
	ring.bottom:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", -ICON_RING, -ICON_RING)
	ring.bottom:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", ICON_RING, -ICON_RING)
	ring.bottom:SetHeight(ICON_RING)
	ring.left:SetPoint("TOPLEFT", icon, "TOPLEFT", -ICON_RING, ICON_RING)
	ring.left:SetPoint("BOTTOMLEFT", icon, "BOTTOMLEFT", -ICON_RING, -ICON_RING)
	ring.left:SetWidth(ICON_RING)
	ring.right:SetPoint("TOPRIGHT", icon, "TOPRIGHT", ICON_RING, ICON_RING)
	ring.right:SetPoint("BOTTOMRIGHT", icon, "BOTTOMRIGHT", ICON_RING, -ICON_RING)
	ring.right:SetWidth(ICON_RING)
	return ring
end

local function PaintRing(ring, r, g, b)
	for _, tex in pairs(ring) do
		Agio.Theme.Color(tex, "text", r, g, b, 1)
	end
end

-- A 1 px rule of the prototype's `.sep` across the aside.
local function Rule(body, y)
	local line = body:CreateTexture(nil, "ARTWORK")
	line:SetHeight(1)
	line:SetPoint("TOPLEFT", body, "TOPLEFT", 0, y)
	line:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, y)
	local c = Agio.Theme.Token("rule")
	Agio.Theme.Color(line, "rule", c[1], c[2], c[3], c[4])
	return line
end

-- A full-width action button with its icon at the left of the label (the label stays centred).
local function ActionButton(body, text, iconName, variant, onClick)
	local Theme = Agio.Theme
	local btn = Theme.Button.Create(body, { text = text, variant = variant, width = BUTTON_W, height = BUTTON_H, onClick = onClick })
	local icon = btn:CreateTexture(nil, "OVERLAY")
	icon:SetSize(BUTTON_ICON, BUTTON_ICON)
	Theme.Icon(icon, iconName, variant == "primary" and "on" or "text")
	-- The icon and the label centre as one group.
	btn._label:ClearAllPoints()
	btn._label:SetPoint("CENTER", btn, "CENTER", (BUTTON_ICON + BUTTON_ICON_GAP) / 2, Theme.Text.MiddleY("button"))
	icon:SetPoint("RIGHT", btn._label, "LEFT", -BUTTON_ICON_GAP, 0)
	btn:SetPoint("LEFT", body, "LEFT", 0, 0)
	btn:SetPoint("RIGHT", body, "RIGHT", 0, 0)
	return btn
end

--- Creates the detail in `host` (the aside's frame). Its content is built once and filled by Show and Empty.
---@param host Frame
---@return table detail
function Detail.Create(host)
	local Theme = Agio.Theme
	local d = { _host = host, _actions = {} }

	d.empty = Theme.CreateText(host, "small", "muted")
	d.empty:SetPoint("CENTER", host, "CENTER", 0, 0)
	d.empty:SetWidth(240)
	d.empty:SetJustifyH("CENTER")

	d.body = CreateFrame("Frame", nil, host)
	d.body:SetAllPoints(host)

	d.icon = d.body:CreateTexture(nil, "ARTWORK")
	d.icon:SetSize(ICON, ICON)
	d.icon:SetPoint("TOPLEFT", d.body, "TOPLEFT", ICON_RING, -ICON_RING)
	d.ring = NewRing(d.body, d.icon)

	-- The name: the prototype's header name, 14 px semibold (the "tab" font at the header size).
	d.name = Theme.CreateText(d.body, "tab", 13)
	d.name:SetPoint("LEFT", d.icon, "RIGHT", ICON_GAP, 0)
	d.name:SetPoint("RIGHT", d.body, "RIGHT", 0, 0)
	d.name:SetJustifyH("LEFT")

	-- The period sits under the icon, the prototype's "Últimos 7 días" line.
	d.period = Theme.CreateText(d.body, "small", "muted")
	d.period:SetPoint("TOPLEFT", d.body, "TOPLEFT", 0, -46)

	Rule(d.body, -RULE_TOP)

	d.rows = {}
	for i = 1, 6 do
		local y = -(ROW_TOP + (i - 1) * ROW_STEP)
		local label = Theme.CreateText(d.body, "cell", "muted")
		local value = Theme.CreateText(d.body, "cell", "text")
		label:SetPoint("TOPLEFT", d.body, "TOPLEFT", 0, y)
		value:SetPoint("TOPRIGHT", d.body, "TOPRIGHT", 0, y)
		label:SetJustifyH("LEFT")
		value:SetJustifyH("RIGHT")
		d.rows[i] = { label = label, value = value }
	end

	Rule(d.body, -RULE_BOTTOM)

	-- The sale price chart, then its caption under it (the prototype's order).
	d.chart = Agio.UI.ChartWidget.Create(d.body, { sparkline = true, frame = false })
	d.chart:SetPoint("TOPLEFT", d.body, "TOPLEFT", 0, -CHART_TOP)
	d.chart:SetPoint("RIGHT", d.body, "RIGHT", 0, 0)
	d.chart:SetHeight(CHART_H)

	d.caption = Theme.CreateText(d.body, "small", "muted")
	d.caption:SetPoint("TOPLEFT", d.chart, "BOTTOMLEFT", 0, -8)

	-- "Buscar en la Subasta" is the filled accent action of the aside (the prototype's kind "p"), "Ver sus movimientos" the outlined one.
	d.movesBtn = ActionButton(d.body, Text("detail_moves"), "list", nil, function()
		if d._onMoves then
			d._onMoves()
		end
	end)
	d.movesBtn:SetPoint("BOTTOM", d.body, "BOTTOM", 0, 0)
	d.findBtn = ActionButton(d.body, Text("detail_find"), "gavel", "primary", function()
		if d._onFind then
			d._onFind()
		end
	end)
	d.findBtn:SetPoint("BOTTOM", d.movesBtn, "TOP", 0, 8)

	d.labels = {
		Text("detail_sold"), Text("detail_avg_sale"), Text("detail_bought"),
		Text("detail_avg_buy"), Text("detail_gain"), Text("detail_expired"),
	}
	return d
end

local function ShowEmpty(d, text)
	d.body:Hide()
	d.empty:SetText(text or "")
	d.empty:Show()
	Agio.Theme.Text.OnContainerShown(d.empty)
end

--- Shows the empty text of the section (no item to show).
---@param text string
function Detail.Empty(d, text)
	ShowEmpty(d, text)
end

--- Shows one item. `item` = { id (number|nil), name, period (text), values (6 texts in the order of the labels), prices
--- (numbers, oldest first), find (fun), moves (fun) }.
---@param item table
function Detail.Show(d, item)
	d.empty:Hide()
	d.body:Show()
	Agio.Theme.Text.OnContainerShown(d.body)
	d._onFind = item.find
	d._onMoves = item.moves
	if item.id and Agio.ItemInfo then
		local icon = Agio.ItemInfo.ResolveIcon({ id = item.id }, nil)
		if icon == nil then
			Agio.ItemInfo.Request(item.id)
		end
		d.icon:SetTexture(icon or Agio.ItemInfo.DEFAULT_ICON)
	end
	d.name:SetText(item.name or "")
	-- The name takes the item's quality colour (the prototype's .q0-.q5); the text colour while the client has not cached it.
	local quality = item.id and Agio.ItemInfo and Agio.ItemInfo.Quality(item.id)
	if quality ~= nil then
		local r, g, b = Agio.Theme.QualityColor(quality)
		Agio.Theme.SetTextColor(d.name, r, g, b, 1)
		PaintRing(d.ring, r, g, b)
	else
		local text = Agio.Theme.Token("text")
		Agio.Theme.SetTextColor(d.name, text[1], text[2], text[3], 1)
		PaintRing(d.ring, text[1], text[2], text[3])
	end
	d.period:SetText(item.period or "")
	for i = 1, #d.rows do
		d.rows[i].label:SetText(d.labels[i])
		d.rows[i].value:SetText(item.values[i] or "")
	end
	d.caption:SetText(Text("detail_price_caption", Lower(item.period)))
	local points = {}
	for i = 1, #(item.prices or {}) do
		points[i] = { label = "", account = item.prices[i] }
	end
	d.chart:SetData(points, 1, { identity = tostring(item.id) .. "|" .. tostring(item.period) })
	d.findBtn:SetEnabled(item.id ~= nil)
end

return Detail
