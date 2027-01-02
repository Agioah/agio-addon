-- BuyHeader: the header card of the offers column of the Buy tab (prototype ah.js .ah-mh): the name of the open item, its
-- favorite star, the quantity field with its unit selector (Cantidad | Max | Stack) and the stack size "× N". It builds the
-- widgets and lays them out in one line, or in two when the column is narrow. What the item is, what a click on the star does
-- and what a typed quantity means stay in BuyView, which talks to this card through the table `S`:
--   S.Item()              the selected item, nil when there is none
--   S.BrowseMode()        true while no auction house is open (Ver subasta): the controls are hidden
--   S.OnAmountTyped()     a quantity was typed by hand
--   S.SetQtyUnit(key)     the selector picked a unit: "units", "max" or "stacks" (BuyView is the writer of the preference)
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local BuyHeader = {}
Agio.UI.BuyHeader = BuyHeader

-- The card's height with one line and with two, the gap between the lines and the star's button.
-- HEAD_ONE_H reserves room for the optional subtitle under the item's name (#241) so late data never moves the header.
local HEAD_ONE_H, HEAD_TWO_H, HEAD_LINE_GAP, HEAD_STAR = 52, 88, 10, 28

local function Text(key, ...)
	return Agio.Strings and Agio.Strings.T("ah", key, ...) or tostring(key)
end

-- The favorite ribbon of the open item's button (Icons.BindFavorite).
local function SetFavoriteIcon(tex, isFav)
	if not tex then return end
	Agio.Theme.Icons.BindFavorite(tex, isFav)
end

--- The parts of the header the Buy view reads and drives.
---@class AHBuyHeader
---@field qtyBox AgioKitInlineField the quantity field of the tab
---@field star Button the favorite star
---@field subtitle FontString the optional line under the item name (#241)
---@field unitFrame Frame|nil the unit selector, nil when the kit has none
---@field stackSize FontString the "× N" beside the field
---@field StacksMode fun(): boolean the field counts whole stacks
---@field Layout fun() lays the card out for the selected item
---@field SetTitle fun(text: string|nil, r: number, g: number, b: number, a: number)
---@field SetSubtitle fun(text: string|nil)
---@field SetFavorite fun(isFav: boolean)
---@field SetUnit fun(key: string) the selector shows this unit
---@field PlaceStar fun() puts the star on the card, or hides it in browse mode
---@field LayoutForTests fun(width: number): table

---@param card Frame the header card, already placed and painted by the Buy view
---@param S table the Buy view's state (see the top of the file)
---@return AHBuyHeader
function BuyHeader.Create(card, S)
	local Theme = Agio.Theme
	local BV = Agio.MODULES.BuyValidation

	local centerTop = CreateFrame("Frame", nil, card)
	centerTop:SetHeight(36)
	centerTop:SetPoint("TOPLEFT", card, "TOPLEFT", 10, -8)
	centerTop:SetPoint("TOPRIGHT", card, "TOPRIGHT", -10, -8)

	-- The item's name: the prototype's header name (15 px, weight 600).
	local offersTitle = Theme.CreateText(centerTop, "item_title", "text")
	offersTitle:SetPoint("LEFT", 1, 6)
	offersTitle:SetJustifyH("LEFT")
	offersTitle:SetWordWrap(false)

	-- Optional subtitle under the item name: item level for equipment, capacity and type for containers (#241).
	-- Always inside the reserved header height so late-arriving data never moves the header.
	local offersSubtitle = Theme.CreateText(centerTop, "small", "muted")
	offersSubtitle:SetPoint("TOPLEFT", offersTitle, "BOTTOMLEFT", 0, -2)
	offersSubtitle:SetPoint("RIGHT", offersTitle, "RIGHT", 0, 0)
	offersSubtitle:SetJustifyH("LEFT")
	offersSubtitle:SetWordWrap(false)
	offersSubtitle:Hide()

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
	-- The unit of the field: "units" (MAX) or "stacks" (Stack). In stacks mode the field counts whole stacks of the selected
	-- item's stack size, shown beside it as "× N". Only an item with a quantity field has the selector.
	local function StacksMode()
		local selectedItem = S.Item()
		return selectedItem ~= nil and BV.QtyUnit(selectedItem) == "stacks"
	end
	-- The field and the pills exist only for a stackable commodity (BV.ShowQuantity). The field is hidden in max mode, which
	-- buys without it; see LayoutCenterTop.
	local function FieldShown()
		local selectedItem = S.Item()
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
			S.OnAmountTyped()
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
	-- text size. The Buy view writes the preference (S.SetQtyUnit).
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
			onSelect = S.SetQtyUnit,
		})
	end
	-- "× N": the stack size of the selected item, beside the field in stacks mode (hidden while the size is unknown).
	local stackSizeLbl = Theme.CreateText(centerTop, "dim", 9)
	stackSizeLbl:Hide()
	-- The title's full text (SetOffersTitle). LayoutCenterTop cuts it to the room the controls leave, so the title never
	-- runs under them at any text size.
	local titleFull = ""
	local subtitleFull = ""

	-- The width the header takes from the right edge up to the title, gaps and the title's left inset (2 px) included.
	-- headerWidthOverride (offline tests and the smoke run, see header.LayoutForTests) replaces the measured width.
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
			if subtitleFull ~= "" then
				Agio.Theme.Text.Fit(offersSubtitle, subtitleFull, avail)
				offersSubtitle:Show()
			else
				offersSubtitle:Hide()
			end
		else
			offersTitle:SetText(titleFull)
			if subtitleFull ~= "" then
				offersSubtitle:SetText(subtitleFull)
				offersSubtitle:Show()
			else
				offersSubtitle:Hide()
			end
		end
	end

	-- The header card holds one line, or two when the column is too narrow for the controls beside the name (.ah-mh wraps):
	-- then the name and its star stand over the controls, which start at the left.
	local function ControlsWidth(pills, field, showSize)
		local w = 0
		if pills and unitSelector then w = w + (unitSelector.frame:GetWidth() or 0) end
		if showSize then w = w + 6 + (Agio.Theme.Text.Measure(stackSizeLbl, 0) or 0) end
		if field then w = w + 6 + (quickQtyBox:GetWidth() or 0) end
		return w
	end

	local function LayoutHeaderInTwoLines(pills, field, showSize)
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
	-- another; the name takes what is left. In browse mode the star sits in the list (header.PlaceStar) and no control is
	-- placed here.
	local function LayoutCenterTop()
		local selectedItem, browseMode = S.Item(), S.BrowseMode()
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
		local controls = ControlsWidth(pills, field, showSize)
		local total = headerWidthOverride or centerTop:GetWidth() or 0
		local headWraps = not browseMode and controls > 0 and total > 0 and 10 + HEAD_STAR + 10 + controls > total
		card:SetHeight(headWraps and HEAD_TWO_H or HEAD_ONE_H)
		if headWraps then
			LayoutHeaderInTwoLines(pills, field, showSize)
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
		offersTitle:SetPoint("LEFT", 1, 6)
		if anchor then
			offersTitle:SetPoint("RIGHT", anchor, "LEFT", -8, 0)
		else
			offersTitle:SetPoint("RIGHT", centerTop, "RIGHT", -2, 0)
		end
		FitOffersTitle(TitleRoom(used))
	end

	LayoutCenterTop()
	centerTop:SetScript("OnSizeChanged", LayoutCenterTop)
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(LayoutCenterTop)
	end

	---@type AHBuyHeader
	local header = {
		qtyBox = quickQtyBox,
		star = favToggleBtn,
		subtitle = offersSubtitle,
		unitFrame = unitSelector and unitSelector.frame or nil,
		stackSize = stackSizeLbl,
		StacksMode = StacksMode,
		Layout = LayoutCenterTop,
		-- The title of the offers column (an item's name, or the prompt to pick one) is kept in full and fitted by the layout.
		SetTitle = function(text, r, g, b, a)
			titleFull = tostring(text or "")
			LayoutCenterTop()
			offersTitle:SetTextColor(r, g, b, a)
		end,
		SetSubtitle = function(text)
			subtitleFull = type(text) == "string" and text or ""
			FitOffersTitle(lastHeader.room)
		end,
		SetFavorite = function(isFav)
			SetFavoriteIcon(favToggleTex, isFav)
		end,
		SetUnit = function(key)
			if unitSelector then
				unitSelector:SetSelected(key, true)
			end
		end,
		PlaceStar = function()
			favToggleBtn:ClearAllPoints()
			if S.BrowseMode() then
				-- Browse mode has no mid header to hold the star (prototype: the browse list has no star), so it is hidden.
				favToggleBtn:Hide()
			else
				favToggleBtn:SetParent(centerTop)
				favToggleBtn:SetPoint("RIGHT", 0, 0)
				favToggleBtn:Show()
			end
		end,
		-- Offline tests and the smoke run: lays the header out at `width` px (the client sizes centerTop by its anchors) and
		-- reports the width the controls on the right take (`used`, the title's inset included), the room left for the title
		-- (`room`), the header width and the title as it is shown.
		LayoutForTests = function(width)
			headerWidthOverride = tonumber(width)
			LayoutCenterTop()
			headerWidthOverride = nil
			-- The controls themselves: each one is anchored to its right neighbour (the star is the rightmost), so the smoke run
			-- reads the order from the anchors. pills is nil when the unit selector does not exist.
			local pillsFrame = unitSelector and unitSelector.frame or nil
			return {
				used = lastHeader.used, width = lastHeader.width, room = lastHeader.room,
				title = offersTitle:GetText(), titleWidth = Agio.Theme.Text.Measure(offersTitle, 0) or 0,
				star = favToggleBtn, field = quickQtyBox, size = stackSizeLbl, pills = pillsFrame, titleFrame = offersTitle,
				fieldShown = quickQtyBox:IsShown() == true,
				pillsShown = pillsFrame ~= nil and pillsFrame:IsShown() == true,
				sizeText = stackSizeLbl:IsShown() and stackSizeLbl:GetText() or nil,
			}
		end,
	}
	return header
end

return BuyHeader
