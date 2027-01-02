-- OfferGrid: the reusable pieces of the offer grids (Buy, Sell competition and Sniper rows). The row buy button is a
-- dumb component: it renders "Comprar" or "Confirmar" only from the BuyButtonState of the offer it is bound to
-- (BuyCoordinator.GetButtonState), as plain text with no count, and it keeps no purchase state of its own.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local Enums = Agio.Enums
local State = Enums.BuyButtonState

---@class TWOfferGrid
local OfferGrid = {}
Agio.UI.OfferGrid = OfferGrid

-- Which offer each rendered button shows and whether it can be bought at all ({ key, purchasable }). Weak keys: a row
-- that is released drops its binding.
local bound = setmetatable({}, { __mode = "k" })

--- Text of the row buy button for a state. IN_FLIGHT shows the plain buy label (never dots or counts).
---@param state TWBuyButtonState
---@return string
function OfferGrid.BuyButtonText(state)
	local BV = Agio.MODULES.BuyValidation
	if state == State.PENDING_CONFIRM then
		return BV.Text("btn_confirm")
	end
	return BV.Text("btn_buy")
end

-- Opacity of a button that cannot be pressed now: a row without a buyout.
local INERT_ALPHA = 0.45

---@param btn table
---@param inert boolean
local function SetInert(btn, inert)
	if inert then
		if btn.Disable then btn:Disable() end
		btn._twInert = true
		btn:SetAlpha(INERT_ALPHA)
	elseif btn._twInert then
		if btn.Enable then btn:Enable() end
		btn._twInert = false
		btn:SetAlpha(1)
	end
end

---@param btn table
---@param state TWBuyButtonState
---@param purchasable boolean|nil false for a row without a buyout (it is never bought)
function OfferGrid.RenderBuyButton(btn, state, purchasable)
	if not btn then
		return
	end
	local text = OfferGrid.BuyButtonText(state)
	if Agio.Kit and type(Agio.Kit.StopButtonWait) == "function" then
		Agio.Kit.StopButtonWait(btn, text)
	elseif btn._label then
		btn._label:SetText(text)
	end
	Agio.Theme.SetButtonActive(btn, state == State.PENDING_CONFIRM)
	SetInert(btn, purchasable == false)
end

--- Both labels a row buy button can show, Comprar and Confirmar. The button keeps the width of the wider one, so a click
--- that changes its label never moves the button or the columns (the prototype's A.swap).
---@return string[]
function OfferGrid.BuyLabels()
	return { OfferGrid.BuyButtonText(State.IDLE), OfferGrid.BuyButtonText(State.PENDING_CONFIRM) }
end

--- Width of a row buy button: its widest label at the current text scale, never below `minW`. The column of the buttons
--- takes this width, the same width the button itself keeps (Kit.FitButtonToLabels).
---@param minW number
---@return number
function OfferGrid.BuyWidth(minW)
	return Agio.Kit.LabelsWidth(OfferGrid.BuyLabels(), minW)
end

--- The row buy button of an offer (OfferGrid.CreateBuyButton): a button with its label and the text it returns to.
---@class AHOfferBuyButton: AgioThemeCreateButton
---@field _label FontString|nil
---@field _defaultLabel string|nil

--- Creates the row buy button (the prototype's small button, its label centred and never wrapped).
---@param parent table
---@param width number minimum width
---@param height number|nil
---@return AHOfferBuyButton
function OfferGrid.CreateBuyButton(parent, width, height)
	local text = OfferGrid.BuyButtonText(State.IDLE)
	local btn = Agio.Theme.Button.Create(parent, { variant = "small", text = text, width = width, height = height or 24 })
	---@cast btn AHOfferBuyButton
	btn._defaultLabel = text
	if btn._label and btn._label.SetWordWrap then
		btn._label:SetWordWrap(false)
	end
	if btn._label and btn._label.SetJustifyH then
		btn._label:SetJustifyH("CENTER")
	end
	Agio.Kit.FitButtonToLabels(btn, OfferGrid.BuyLabels(), width)
	return btn
end

--- Binds a button to the offer it shows and renders that offer's current state. Call it every time a row is drawn.
---@param btn table
---@param offerKey string
---@param purchasable boolean|nil false for a row without a buyout: the button is dimmed and inert
function OfferGrid.BindBuyButton(btn, offerKey, purchasable)
	if not btn then
		return
	end
	local live = purchasable ~= false
	bound[btn] = { key = offerKey, purchasable = live }
	local Coordinator = Agio.MODULES.BuyCoordinator
	OfferGrid.RenderBuyButton(btn, Coordinator.GetButtonState(offerKey), live)
end

--- Action of a click on a Sell competition row. Primary click selects; middle click marks the Flip Radar on that tab
--- (the target of the profit column), in both modes. It never buys.
---@param button string "LeftButton" | "MiddleButton" (or the Up variants)
---@return TWRowClickAction
function OfferGrid.RowClickAction(button)
	if button == "MiddleButton" or button == "MiddleButtonUp" then
		return Enums.RowClickAction.RADAR
	end
	return Enums.RowClickAction.SELECT
end

-- A list row (the prototype's .ah-li, .ql-row and .sl-row) looks like a table row: the variation's row height, the stripe of
-- the even rows, the hover of the row under the pointer, and the selected row tinted with its accent bar. The stripe and
-- the hover are painted by Theme.Paint (role table.row) on the row; the selection by Theme.Selection on a texture the row
-- owns, made by BindListRow(row, true). A row that draws its own selection (the Sell bags, with their radar marks) binds
-- without it.

---@class AHListRow: Button
---@field _listSel Texture|nil the selection texture (tint and accent bar), when the row has one
---@field _listEven boolean|nil
---@field _listSelected boolean|nil
---@field _listHover boolean|nil
---@field _listBound boolean|nil

--- Prepares a list row once, when it is created: its hover and, when `withSelection` is true, its selection texture.
---@param row AHListRow
---@param withSelection boolean|nil
function OfferGrid.BindListRow(row, withSelection)
	if not row or row._listBound then
		return
	end
	row._listBound = true
	if withSelection == true then
		row._listSel = row:CreateTexture(nil, "ARTWORK")
		row._listSel:SetAllPoints(row)
	end
	row:HookScript("OnEnter", function(self)
		self._listHover = true
		OfferGrid.PaintListRow(self)
	end)
	row:HookScript("OnLeave", function(self)
		self._listHover = false
		OfferGrid.PaintListRow(self)
	end)
end

--- Paints a list row from its state. `even` is the row's place in the visible list (striped when true) and `selected`
--- the row the player picked; a selected row shows no hover. Either one left nil keeps its last value.
---@param row AHListRow
---@param even boolean|nil
---@param selected boolean|nil
function OfferGrid.PaintListRow(row, even, selected)
	if not row then
		return
	end
	if even ~= nil then
		row._listEven = even == true
	end
	if selected ~= nil then
		row._listSelected = selected == true
	end
	local hover = row._listHover == true and row._listSelected ~= true
	Agio.Theme.Paint(row, "table.row", { even = row._listEven == true, hover = hover })
	if row._listSel then
		Agio.Theme.Selection(row._listSel, row._listSelected and 1 or 0)
	end
end

local FAV_MARK = 16 -- the prototype's .ah-fv svg

--- Paints the favorite ribbon of a list row (the prototype's .ah-fv) on its two textures: `_favTex`, the ribbon, over
--- `_favBase`, a dark one. Delegates to Agio.Theme.Icons.PaintFavoriteMark.
---@param row table a row with `_favTex` and `_favBase`
---@param isFav boolean
function OfferGrid.PaintFavoriteMark(row, isFav)
	Agio.Theme.Icons.PaintFavoriteMark(row, isFav, FAV_MARK)
end

-- The empty state of a list (the prototype's .empty): an icon over its caption, both in the middle of the list's box.
local EMPTY_ICON = 28 -- the prototype's .empty svg.i
local EMPTY_GAP = 8 -- between the icon and the caption
local EMPTY_PAD = 10 -- the caption's room at each side

---@class AHListEmpty
---@field frame Frame
---@field Set fun(self: AHListEmpty, text: string|nil, icon: string|nil) shows the caption and its icon (a Theme icon name), or hides the state when text is nil

--- Creates the empty state of a list box. It covers the box, shows nothing until Set is called with a text.
---@param box Frame
---@return AHListEmpty
function OfferGrid.CreateListEmpty(box)
	local Theme = Agio.Theme
	local frame = _G.CreateFrame("Frame", nil, box)
	frame:SetAllPoints(box)
	local body = _G.CreateFrame("Frame", nil, frame)
	body:SetPoint("CENTER", frame, "CENTER", 0, 0)
	local icon = body:CreateTexture(nil, "ARTWORK")
	icon:SetSize(EMPTY_ICON, EMPTY_ICON)
	icon:SetPoint("TOP", body, "TOP", 0, 0)
	local label = Theme.CreateText(body, "muted", 12)
	label:SetPoint("TOP", icon, "BOTTOM", 0, -EMPTY_GAP)
	label:SetJustifyH("CENTER")
	label:SetWordWrap(true)
	-- The caption wraps in the box's width; the body is as tall as the icon and the wrapped caption.
	local function Layout()
		local w = math.max(0, (frame:GetWidth() or 0) - 2 * EMPTY_PAD)
		label:SetWidth(w)
		body:SetSize(w, EMPTY_ICON + EMPTY_GAP + math.ceil(label:GetStringHeight() or 0))
	end
	frame:SetScript("OnSizeChanged", Layout)
	if Theme.Text and Theme.Text.OnFontsChanged then
		Theme.Text.OnFontsChanged(function()
			if frame:IsShown() then
				Layout()
			end
		end)
	end
	frame:Hide()
	local empty = { frame = frame }
	function empty:Set(text, iconName)
		if text == nil then
			frame:Hide()
			return
		end
		label:SetText(text)
		Theme.Icons.Bind(icon, iconName or "bag", "muted")
		Layout()
		frame:Show()
	end
	return empty
end

-- The loading rows of a list: an icon square, a name bar (its share of the row, by turns) and a price bar.
local SKELETON = { ICON = 18, PAD = 8, BAR_H = 8, PRICE_W = 44, NAMES = { 0.48, 0.34, 0.56, 0.4, 0.3 }, LOW = 0.35, DUR = 1.2 }

-- Seconds of the fade of a row that got another item because the list was ordered again.
OfferGrid.ORDER_FADE_SEC = 0.18

--- The quick fade of a list that is ordered again: only the rows on screen whose item changed place fade in, the others stay
--- still. The list calls Drawn at the end of each draw. A draw with another `view` (a scroll, another list or order) fades nothing:
--- the player asked for it.
---@return table fade  Drawn(view, drawn)
function OfferGrid.NewOrderFade()
	local fade = { view = nil, keys = {}, faded = 0 }

	---@param view string  what the list shows: its order, its scroll and its source
	---@param drawn { row: table, key: any, still: boolean|nil }[]  the rows on screen, from the top; `still` never fades
	function fade.Drawn(view, drawn)
		local before = fade.keys
		local keys = {}
		local same = fade.view == view and #before == #drawn
		fade.faded = 0
		for i = 1, #drawn do
			local row, key = drawn[i].row, drawn[i].key
			keys[i] = key
			if row._orderFade then
				-- A draw in the middle of a fade ends it: a row never stays half seen.
				row._orderFade = nil
				Agio.Motion.CancelProgress(row)
				if not drawn[i].still then
					row:SetAlpha(1)
				end
			end
			if same and before[i] ~= key and not drawn[i].still then
				row._orderFade = true
				fade.faded = fade.faded + 1
				-- The alpha of the row alone: an animation group ends by resetting the alpha of its textures (the stripes were lost).
				Agio.Motion.Reveal(row, OfferGrid.ORDER_FADE_SEC)
			end
		end
		fade.view, fade.keys = view, keys
	end

	return fade
end

--- The loading state of a list box: rows with no text that breathe while the list is prepared (steady with the animations off).
--- Set(true, rowH) shows as many rows as the box holds; Set(false) hides them.
---@param box Frame
---@return table skeleton its frame and its Set
function OfferGrid.CreateListSkeleton(box)
	local Theme = Agio.Theme
	local frame = _G.CreateFrame("Frame", nil, box)
	frame:SetAllPoints(box)
	frame:Hide()
	local rows = {}
	local skeleton = { frame = frame, rows = rows, shown = false }

	local function Block(alpha)
		local tex = frame:CreateTexture(nil, "ARTWORK")
		tex:SetTexture("Interface\\Buttons\\WHITE8X8")
		Theme.Color(tex, "muted", alpha)
		return tex
	end

	local function Layout(rowH)
		local width = frame:GetWidth() or 0
		local count = math.max(1, math.ceil((frame:GetHeight() or 0) / rowH))
		for i = 1, math.max(count, #rows) do
			local row = rows[i]
			if not row and i <= count then
				row = { icon = Block(0.30), name = Block(0.30), price = Block(0.20) }
				rows[i] = row
			end
			local shown = i <= count
			local y = -((i - 1) * rowH + rowH / 2)
			row.icon:SetSize(SKELETON.ICON, SKELETON.ICON)
			row.icon:ClearAllPoints()
			row.icon:SetPoint("LEFT", frame, "TOPLEFT", SKELETON.PAD, y)
			row.name:SetSize(math.max(24, width * SKELETON.NAMES[(i - 1) % #SKELETON.NAMES + 1]), SKELETON.BAR_H)
			row.name:ClearAllPoints()
			row.name:SetPoint("LEFT", row.icon, "RIGHT", SKELETON.PAD, 0)
			row.price:SetSize(SKELETON.PRICE_W, SKELETON.BAR_H)
			row.price:ClearAllPoints()
			row.price:SetPoint("RIGHT", frame, "TOPRIGHT", -2 * SKELETON.PAD, y)
			row.icon:SetShown(shown)
			row.name:SetShown(shown)
			row.price:SetShown(shown)
		end
	end

	---@param shown boolean
	---@param rowH number|nil
	function skeleton:Set(shown, rowH)
		if shown then
			Layout(rowH or 30)
		end
		if shown == self.shown then
			return
		end
		self.shown = shown
		if shown then
			frame:Show()
			Agio.Motion.Pulse(frame, SKELETON.LOW, 1, SKELETON.DUR)
		else
			Agio.Motion.Stop(frame)
			frame:Hide()
		end
	end

	-- The tokens of the skin are read when a block is painted: a new skin paints them again.
	Theme.OnChange(function()
		for i = 1, #rows do
			Theme.Color(rows[i].icon, "muted", 0.30)
			Theme.Color(rows[i].name, "muted", 0.30)
			Theme.Color(rows[i].price, "muted", 0.20)
		end
	end)
	return skeleton
end

-- Warning triangle shown directly before a unit price that is far below the median of the first five offers (#221).
-- It sits inside the price column immediately left of the right-aligned price text, never moving the column.
local PRICE_WARN_SIZE = 12
local PRICE_WARN_GAP = 4

---@class AHPriceWarnHit: Frame
---@field _tex Texture|nil
---@field _tipTitle string|nil
---@field _tipBody string|nil

---@param row table the offer or competition row
---@param cell FontString|nil the price cell FontString (nil hides the triangle)
---@param show boolean
---@param tipTitle string|nil
---@param tipBody string|nil
function OfferGrid.PlacePriceWarning(row, cell, show, tipTitle, tipBody)
	local hit = row._priceWarn ---@type AHPriceWarnHit|nil
	if not show or not cell then
		if hit then
			hit:Hide()
		end
		return
	end
	if not hit then
		local created = CreateFrame("Frame", nil, cell:GetParent() or row)
		---@cast created AHPriceWarnHit
		hit = created
		hit:SetSize(PRICE_WARN_SIZE + 2, PRICE_WARN_SIZE + 2)
		hit:EnableMouse(true)
		local propagate = hit["SetPropagateMouseClicks"]
		if type(propagate) == "function" then
			propagate(hit, true)
		end
		local tex = hit:CreateTexture(nil, "OVERLAY")
		tex:SetSize(PRICE_WARN_SIZE, PRICE_WARN_SIZE)
		tex:SetPoint("CENTER", hit, "CENTER", 0, 0)
		Agio.Theme.Icons.Bind(tex, "warning", "warn")
		hit._tex = tex
		hit:SetScript("OnEnter", function(self)
			local tt = _G.GameTooltip
			if not tt or not self._tipTitle then
				return
			end
			tt:SetOwner(self, "ANCHOR_RIGHT")
			tt:SetText(self._tipTitle, 1, 0.82, 0.2)
			if self._tipBody and self._tipBody ~= "" then
				tt:AddLine(self._tipBody, 0.9, 0.9, 0.9, true)
			end
			tt:Show()
		end)
		hit:SetScript("OnLeave", function()
			if _G.GameTooltip and _G.GameTooltip.Hide then
				_G.GameTooltip:Hide()
			end
		end)
		row._priceWarn = hit
	end
	hit._tipTitle = tipTitle
	hit._tipBody = tipBody
	local rawW = cell.GetStringWidth and cell:GetStringWidth() or nil
	local textW = tonumber(rawW) or 0
	if textW <= 0 then
		textW = Agio.Theme.MeasureText(cell, 24) or 24
	end
	hit:ClearAllPoints()
	hit:SetPoint("RIGHT", cell, "RIGHT", -(textW + PRICE_WARN_GAP), 0)
	hit:Show()
end

-- Advisor bar palette: emerald for a normal Goblin batch, red when a warning applies.
local ADVISOR_BAR_OK = { bg = { 0.047, 0.824, 0.616, 0.13 }, edge = { 0.047, 0.824, 0.616, 0.85 } }
local ADVISOR_BAR_WARN = { bg = { 1.0, 0.302, 0.302, 0.13 }, edge = { 1.0, 0.302, 0.302, 0.85 } }

--- Colours of the advisor bar above the offers grid: `bg` and `edge` as rgba tuples. The bar turns red when the price is
--- over the player's limit or the spend is more than 25 % of the player's money, so the warning is visible without reading the line.
---@param warn boolean|nil
---@return table bg
---@return table edge
function OfferGrid.AdvisorBarColors(warn)
	local palette = (warn == true) and ADVISOR_BAR_WARN or ADVISOR_BAR_OK
	return palette.bg, palette.edge
end

-- A purchase changed state: redraw the buttons bound to that offer.
if Agio.Events and Agio.Events.On then
	Agio.Events.On("AH_BUY_STATE", function(offerKey, state)
		for btn, entry in pairs(bound) do
			if entry.key == offerKey then
				OfferGrid.RenderBuyButton(btn, state, entry.purchasable)
			end
		end
	end)
end

return OfferGrid
