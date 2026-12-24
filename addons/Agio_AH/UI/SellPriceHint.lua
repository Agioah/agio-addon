-- The recommended price of the Sell view (#245): the advice, its tooltip, the "Usar" button that puts the recommendation back,
-- the player's price line ("Tu precio") in the competition list, and the dots that mark the recommendation on the competition
-- rows and the bag icons. The rule itself is SellPlanner.RecommendPrice (pure); this file only reads the prices the addon
-- already has (the market price, the vendor comparison and the offers the view holds) and draws them. Nothing here posts an
-- auction. The advice text is built in one place (AdviceText) and every tooltip of the advice shows it: Publicar and the
-- "Tu precio" line.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

---@class AHSellPriceHint
---@class AHHintLine: Frame
---@field _rule Texture the rule across the line
---@field _tagBox Frame the tag's box
---@field _tagFill Texture the tag's solid fill under its edge
---@field _tag FontString the tag text (Tu precio)
---@field _top number|nil the place the line was last put at (from the list's top)

local SellPriceHint = {}
Agio.UI.SellPriceHint = SellPriceHint

local SLIDE_SEC = 0.22 -- the price line's slide when a competition row copies its price (the prototype's 220 ms)
local ICON_DOT = 8 -- the dot on a bag icon (the prototype's .sl-sig)
local ICON_RING = 1.5 -- the dark ring around that dot, per side (the prototype's .sl-sig box-shadow)
local WALL_DOT = 6 -- the dot beside a quantity (the prototype's .sl-wall)
local CELL_DOT_GAP = 4 -- the space between a quantity and its dot
local TAG_PAD = 6 -- the padding of the "Tu precio" tag on each side of its text

local function Text(key, ...)
	return Agio.Strings.T("ah", key, ...)
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		sell_rec_label = { es = "Recomendado", en = "Recommended" },
		sell_rec_wait = { es = "Mejor espera", en = "Better to wait" },
		sell_rec_vendor = { es = "Mejor al vendedor", en = "Better to sell to the vendor" },
		sell_rec_none = { es = "Sin recomendación", en = "No recommendation" },
		sell_rec_use = { es = "Usar", en = "Use" },
		sell_rec_price_line = { es = "Precio recomendado: %s (%d %% del mercado)", en = "Recommended price: %s (%d %% of the market)" },
		sell_rec_yours_line = { es = "Tu precio: %s (%d %% del mercado)", en = "Your price: %s (%d %% of the market)" },
		sell_rec_yours_plain = { es = "Tu precio: %s", en = "Your price: %s" },
		sell_rec_none_why = {
			es = "No hay precio de mercado de este objeto, así que no hay recomendación.",
			en = "This item has no market price, so there is no recommendation.",
		},
		sell_rec_why_nobody = {
			es = "Nadie más vende este objeto en la casa de subastas.",
			en = "Nobody else sells this item in the auction house.",
		},
		sell_rec_why_same = {
			es = "El precio más barato ya está cerca del mercado, así que se iguala.",
			en = "The cheapest offer is already close to the market, so the price matches it.",
		},
		sell_rec_why_under = {
			es = "El precio más barato está en el mercado o por debajo, así que se recomienda un poco por debajo del mercado.",
			en = "The cheapest offer is at or under the market, so the advice is a little under the market.",
		},
		sell_rec_why_wall = {
			es = "Un silver por debajo del lote de %d unidades, el que más unidades tiene a la venta entre los que cuestan hasta el 150 %% del mercado.",
			en = "One silver under the lot of %d units, the one with the most units for sale among those priced up to 150 %% of the market.",
		},
		sell_rec_why_dearer = {
			es = "Todos los lotes cuestan más del 150 % del mercado, así que se recomienda el 150 %.",
			en = "Every lot costs more than 150 % of the market, so the advice is 150 %.",
		},
		sell_rec_why_cheapest = {
			es = "El precio más barato está al %d %% del mercado, muy por debajo; conviene esperar a que suba.",
			en = "The cheapest offer is at %d %% of the market, well under it; it is better to wait for it to rise.",
		},
		sell_rec_why_vendor = {
			es = "El vendedor paga más que la subasta, descontada su comisión.",
			en = "The vendor pays more than the auction nets after its cut.",
		},
		sell_here_tag = { es = "Tu precio", en = "Your price" },
		sell_post_busy = {
			es = "Hay una subasta en curso; espera a que se confirme.",
			en = "An auction is being posted; wait until it is confirmed.",
		},
		sell_post_client_wait = {
			es = "El cliente aún no admite otra subasta; espera un momento.",
			en = "The client is not ready for another auction yet; wait a moment.",
		},
	})
end

--- The recommendation of an item from its competition (SellPlanner.RecommendPrice), with the market price it used. `offers`
--- are the lots the view holds for the item; nil means they are not known, and then there is no recommendation (the box
--- keeps its fallback). The market price counts only as the "typical" value, as the % MKT column does. The NPC comparison
--- is read at the market price: the same rule as the Sell list's NPC marks.
---@param item table|nil
---@param offers table[]|nil
---@return table rec SellPlanner.RecommendPrice's result, plus `market` (copper, 0 when unknown)
function SellPriceHint.Recommend(item, offers)
	local SP = Agio.MODULES.SellPlanner
	local PE = Agio.PriceEngine
	if not item or not PE or type(offers) ~= "table" then
		return { kind = "none", market = 0 }
	end
	local key = item.key or item.id
	local market, _, tag = PE.GetReference(key, { market = true, house = Agio.AH.GetOpenHouseKey() })
	local m = (tag == "typical" and tonumber(market)) or 0
	local vendorWins = false
	if m > 0 and PE.VendorVsAuction then
		local cmp = PE.VendorVsAuction(item.key or ("i:" .. tostring(item.id)), m, SP.PostDefaultQty(item))
		vendorWins = cmp ~= nil and cmp.vendorWins == true
	end
	local rec = SP.RecommendPrice(m, offers, vendorWins)
	rec.market = m
	return rec
end

--- The unit price the box opens on: the recommended price; on the cheapest other offer when it is better to wait; nil when
--- there is no recommendation (the caller keeps its fallback).
---@param rec table
---@return integer|nil
function SellPriceHint.OpeningPrice(rec)
	if rec.kind == "price" then
		return rec.price
	end
	if rec.kind == "wait" and rec.reference then
		return rec.reference
	end
	return nil
end

--- Whether the "Usar" button shows: only for a recommended price that the box does not hold (a wait has no price to put back).
---@param rec table
---@param unit number the price the box holds
---@return boolean
function SellPriceHint.UseShown(rec, unit)
	return rec.kind == "price" and math.floor(tonumber(unit) or 0) ~= rec.price
end

--- The reason of a recommendation, as one full sentence.
---@param rec table
---@return string
local function Reason(rec)
	if rec.kind == "wait" then
		if rec.cause == "vendor" then
			return Text("sell_rec_why_vendor")
		end
		local pct = (rec.market and rec.market > 0 and rec.reference) and math.floor(rec.reference * 100 / rec.market + 0.5) or 0
		return string.format(Text("sell_rec_why_cheapest"), pct)
	end
	local cause = rec.cause
	if cause == "nobody" then
		return Text("sell_rec_why_nobody")
	elseif cause == "same" then
		return Text("sell_rec_why_same")
	elseif cause == "under_market" then
		return Text("sell_rec_why_under")
	elseif cause == "wall" then
		return string.format(Text("sell_rec_why_wall"), rec.wallQty or 0)
	end
	return Text("sell_rec_why_dearer")
end

--- The advice as its tooltip reads it, the one place it is built. `rec` is Recommend's result, `unit` the price the box holds.
--- Returns the title (the advice: "Recomendado", "Mejor espera", "Mejor al vendedor" or "Sin recomendación") and the body lines,
--- in this order: the recommended price with its share of the market (only a price has one), the reason as a sentence, and the
--- player's price with its share when it differs from the recommended one (a wait or no recommendation has no recommended price:
--- then whenever the box holds a price). Without a market price the body says there is no recommendation, and why.
---@param rec table
---@param unit number|nil
---@return string title
---@return string[] lines
function SellPriceHint.AdviceText(rec, unit)
	local market = tonumber(rec.market) or 0
	local held = math.floor(tonumber(unit) or 0)
	local function Pct(copper)
		return math.floor(copper * 100 / market + 0.5)
	end
	local function Yours()
		if held <= 0 then
			return nil
		end
		if market > 0 then
			return string.format(Text("sell_rec_yours_line"), Agio.Money.FormatCompact(held), Pct(held))
		end
		return string.format(Text("sell_rec_yours_plain"), Agio.Money.FormatCompact(held))
	end
	local lines = {}
	local title
	if rec.kind == "price" then
		title = Text("sell_rec_label")
		lines[#lines + 1] = string.format(Text("sell_rec_price_line"), Agio.Money.FormatCompact(rec.price), Pct(rec.price))
		lines[#lines + 1] = Reason(rec)
		if held ~= rec.price then
			lines[#lines + 1] = Yours()
		end
	elseif rec.kind == "wait" then
		title = Text(rec.cause == "vendor" and "sell_rec_vendor" or "sell_rec_wait")
		lines[#lines + 1] = Reason(rec)
		lines[#lines + 1] = Yours()
	else
		title = Text("sell_rec_none")
		lines[#lines + 1] = Text("sell_rec_none_why")
		lines[#lines + 1] = Yours()
	end
	return title, lines
end

--- Shows the advice tooltip at `owner`. `disabled` (the reason a button is disabled, or nil) comes first, as the header; then
--- the advice title and its lines (AdviceText).
---@param owner Frame
---@param rec table
---@param unit number|nil
---@param disabled string|nil
function SellPriceHint.ShowAdvice(owner, rec, unit, disabled)
	local title, body = SellPriceHint.AdviceText(rec, unit)
	local all = {}
	if disabled then
		all[#all + 1] = disabled
	end
	all[#all + 1] = title
	for i = 1, #body do
		all[#all + 1] = body[i]
	end
	Agio.Theme.Tooltip.ShowLines(owner, all)
end

-- The advice tooltip in use: the frame that shows it. Its state reader gives { rec, unit, disabled } now, or nil when the
-- frame shows no advice at the moment. A frame that is hidden, or that the pointer leaves, drops it.
local adviceOwner = nil
-- The state reader of each frame that shows advice (weak keys: a frame that is gone takes its reader with it).
local adviceStates = setmetatable({}, { __mode = "k" })

local function DropAdvice(frame)
	if adviceOwner == frame then
		adviceOwner = nil
		Agio.Theme.Tooltip.Hide()
	end
end

local function ShowAdviceFor(frame)
	local reader = adviceStates[frame]
	local state = reader and reader() or nil
	if not state then
		DropAdvice(frame)
		return
	end
	adviceOwner = frame
	SellPriceHint.ShowAdvice(frame, state.rec, state.unit, state.disabled)
end

--- Makes `frame` show the advice tooltip while the pointer is over it. `state` is a function returning { rec, unit, disabled }
--- read at each show, or nil. Hooks only: the frame keeps its own scripts (a button keeps its hover look).
---@param frame Frame
---@param state fun(): table|nil
function SellPriceHint.BindAdvice(frame, state)
	adviceStates[frame] = state
	frame:HookScript("OnEnter", function(self)
		ShowAdviceFor(self)
	end)
	frame:HookScript("OnLeave", function(self)
		DropAdvice(self)
	end)
	frame:HookScript("OnHide", function(self)
		DropAdvice(self)
	end)
end

--- Called whenever the price, the state of Publicar or the list changes: an open advice tooltip shows its new text, or closes
--- when its frame no longer shows advice or no longer holds the pointer. It never keeps an old text.
function SellPriceHint.RefreshAdvice()
	local frame = adviceOwner
	if not frame then
		return
	end
	if frame:IsShown() and frame:IsMouseOver() then
		ShowAdviceFor(frame)
	else
		DropAdvice(frame)
	end
end

--- The "Usar" control: a small button by the price box. It starts hidden; the view shows it with UseShown.
---@param parent Frame
---@param onUse fun()
---@return Frame
function SellPriceHint.CreateUseButton(parent, onUse)
	local btn = Agio.Theme.Button.Create(parent, {
		text = Text("sell_rec_use"), variant = "small", width = 44, height = 20, onClick = onUse,
	})
	btn:Hide()
	return btn
end

--- The player's price line ("Tu precio") of the competition list, one list row tall: a 1 px accent rule across the row and
--- a small tag. The whole row takes the pointer and shows the advice tooltip (`adviceState`, as BindAdvice); it takes no
--- click, and its wheel scrolls the list it sits in. It covers its own slot only, so the offers beside it keep their clicks
--- and tooltips. `parent` is the competition box; the caller places it with PlaceHereLine.
---@param parent Frame
---@param rowH number
---@param adviceState fun(): table|nil
---@return AHHintLine line
function SellPriceHint.CreateHereLine(parent, rowH, adviceState)
	local Theme = Agio.Theme
	local line = CreateFrame("Frame", nil, parent)
	---@cast line AHHintLine
	line:SetHeight(rowH)
	line:EnableMouse(true)
	line:EnableMouseWheel(true)
	line:SetScript("OnMouseWheel", function(_, delta)
		local list = parent:GetScript("OnMouseWheel")
		if list then
			list(parent, delta)
		end
	end)
	SellPriceHint.BindAdvice(line, adviceState)
	line:Hide()
	line._rule = line:CreateTexture(nil, "ARTWORK")
	line._rule:SetHeight(1)
	line._rule:SetPoint("LEFT", line, "LEFT", 0, 0)
	line._rule:SetPoint("RIGHT", line, "RIGHT", 0, 0)
	line._rule:SetPoint("TOP", line, "TOP", 0, -math.floor(rowH / 2))
	local acc = Theme.Token("acc")
	Theme.Color(line._rule, "acc", acc[1], acc[2], acc[3], 1)
	line._tagBox = CreateFrame("Frame", nil, line)
	line._tagBox:SetHeight(16)
	line._tagBox:SetPoint("LEFT", line, "LEFT", 8, 0)
	Theme.Paint(line._tagBox, "badge.acc", { outline = true })
	-- The prototype's .sl-here span has a solid panel fill under its accent edge: the rule does not show through the tag.
	line._tagFill = line._tagBox:CreateTexture(nil, "BACKGROUND")
	line._tagFill:SetPoint("TOPLEFT", line._tagBox, "TOPLEFT", 1, -1)
	line._tagFill:SetPoint("BOTTOMRIGHT", line._tagBox, "BOTTOMRIGHT", -1, 1)
	local panel = Theme.Token("panel2")
	Theme.Color(line._tagFill, "panel2", panel[1], panel[2], panel[3], 1)
	line._tag = Theme.CreateText(line._tagBox, "badge", 10)
	line._tag:SetPoint("CENTER", line._tagBox, "CENTER", 0, 0)
	line._tag:SetJustifyH("CENTER")
	line._tag:SetWordWrap(false)
	line._tag:SetText(Text("sell_here_tag"))
	local text = Theme.Token("text")
	line._tag:SetTextColor(text[1], text[2], text[3], 1)
	line._tagBox:SetWidth((Theme.MeasureText(line._tag, 60) or 60) + 2 * TAG_PAD)
	return line
end

--- Places the price line at `top` (its offset under the top of `box`), spanning the box to its right pad. With `slide`
--- set and the line already placed at another top, it slides there from its old place (a Motion.Progress run: translation
--- only, 220 ms; with the animations off it lands at once).
---@param line AHHintLine
---@param box Frame
---@param top number
---@param rightPad number
---@param slide boolean|nil
function SellPriceHint.PlaceHereLine(line, box, top, rightPad, slide)
	local from = line._top
	line._top = top
	local function Place(y)
		line:ClearAllPoints()
		line:SetPoint("TOPLEFT", box, "TOPLEFT", 0, -y)
		line:SetPoint("TOPRIGHT", box, "TOPRIGHT", rightPad, -y)
	end
	if slide and from and from ~= top and line:IsShown() then
		Agio.Motion.Progress(line, SLIDE_SEC, function(p)
			Place(top + (from - top) * (1 - p))
		end)
	elseif from == top and Agio.Motion.IsProgressing(line) then
		-- A slide to this same place is still running (the list draws again in the same click): let it finish.
		return
	else
		Agio.Motion.CancelProgress(line)
		Place(top)
	end
end

--- Shows or hides the dot that marks the recommendation on a bag icon: full when it is a good time to sell (a price), a
--- ring when it is better to wait. `rec` nil or "none" hides it. No query is sent for it.
---@param row AHSellBagRow the bag row (its `_icoBox` is the icon's box)
---@param rec table|nil
function SellPriceHint.PaintIconDot(row, rec)
	local Theme = Agio.Theme
	local dot = row._recDot
	if not dot then
		-- The dark ring first, so the dot draws over it: a panel-coloured disc ICON_RING wider than the dot, the same centre.
		local ring = row._icoBox:CreateTexture(nil, "OVERLAY")
		ring:SetSize(ICON_DOT + 2 * ICON_RING, ICON_DOT + 2 * ICON_RING)
		ring:SetPoint("BOTTOMRIGHT", row._icoBox, "BOTTOMRIGHT", 3 + ICON_RING, -3 - ICON_RING)
		Theme.Shape.Apply(ring, "fill", ICON_DOT / 2)
		Theme.Color(ring, "panel2")
		row._recRing = ring
		dot = row._icoBox:CreateTexture(nil, "OVERLAY")
		dot:SetSize(ICON_DOT, ICON_DOT)
		dot:SetPoint("BOTTOMRIGHT", row._icoBox, "BOTTOMRIGHT", 3, -3)
		row._recDot = dot
	end
	if not rec or rec.kind == "none" then
		dot:Hide()
		row._recRing:Hide()
		return
	end
	if rec.kind == "price" then
		Theme.Shape.Apply(dot, "fill", ICON_DOT / 2)
		Theme.Color(dot, "good")
	else
		Theme.Shape.Apply(dot, "ring", ICON_DOT / 2)
		Theme.Color(dot, "warn")
	end
	row._recRing:Show()
	dot:Show()
end

--- Shows or hides the dot beside the quantity of the largest stack the price comes from (the wall lot). It sits left of the
--- quantity's text, by the cell's justification (`align` as the column layout gives it: "RIGHT", "CENTER" or "LEFT").
---@param row AHSellCompRow the competition row (its `_wallDot` is kept on it)
---@param cell FontString the quantity cell
---@param align string|nil
---@param on boolean
function SellPriceHint.PaintWallDot(row, cell, align, on)
	local Theme = Agio.Theme
	local dot = row._wallDot
	if not dot then
		dot = row._view:CreateTexture(nil, "OVERLAY")
		dot:SetSize(WALL_DOT, WALL_DOT)
		row._wallDot = dot
	end
	if not on or not cell then
		dot:Hide()
		return
	end
	local textW = cell:GetStringWidth() or 0
	local cellW = cell:GetWidth() or 0
	dot:ClearAllPoints()
	if align == "LEFT" then
		dot:SetPoint("LEFT", cell, "LEFT", textW + CELL_DOT_GAP, 0)
	elseif align == "CENTER" then
		dot:SetPoint("LEFT", cell, "LEFT", math.max(0, (cellW - textW) / 2 - WALL_DOT - CELL_DOT_GAP), 0)
	else
		dot:SetPoint("RIGHT", cell, "RIGHT", -(textW + CELL_DOT_GAP), 0)
	end
	Theme.Shape.Apply(dot, "fill", WALL_DOT / 2)
	Theme.Color(dot, "acc")
	dot:Show()
end

return SellPriceHint
