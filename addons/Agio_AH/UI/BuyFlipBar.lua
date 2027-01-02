-- BuyFlipBar: the two lines between the header card and the offers table of the Buy tab. The hint line holds the click legend
-- and the "Actualizar ofertas" button, which blinks while the offers are stale. The summary bar under it is one line of
-- information on the middle-click batch, or on the row that is highlighted. It holds the widgets and the texts; which batch or
-- row is marked stays in BuyView, and so does the place of the offers table under them (LayoutOfferArea).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

local BuyFlipBar = {}
Agio.UI.BuyFlipBar = BuyFlipBar

local LEGEND_LINE = 15 -- a line of the 11 px legend (.ah-legend)
local DIM_DELAY_SEC = 0.35 -- short anti-flicker grace period before dimming refresh/search (#219)
local DIM_ALPHA = 0.45

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		offers_busy_reason = {
			es = "La subasta está ocupada. Podrás actualizar en un momento.",
			en = "The auction house is busy. You can refresh in a moment.",
		},
	})
end

local function Text(key, ...)
	return Agio.Strings and Agio.Strings.T("ah", key, ...) or tostring(key)
end

-- The warning of a quote, for the end of its line: the price over the player's limit first, else the wallet share. nil when
-- none applies. The purchase checks the same two things in the same order (BuyPolicy). It never blocks the purchase.
local function QuoteWarning(selectedItem, qty, cost)
	if not selectedItem then
		return nil
	end
	local Lot = Agio.MODULES.BuyLot
	return Agio.MODULES.BuyCoordinator.PriceWarning(selectedItem, nil, qty, cost)
		or (Lot.ExceedsWalletShare(cost, Agio.Money.PlayerCopper()) and Lot.WalletWarningText()) or nil
end

-- Advisor summary of the green batch only: units, stacks, spend and estimated net profit.
-- Returns the line and whether a warning applies (the bar turns red with it).
---@param batch table|nil BuyLot.CurrentBatch
---@param selectedItem table|nil
---@return string|nil summary, boolean warned
local function LotSummary(batch, selectedItem)
	if not batch or batch.targetPrice <= 0 then
		return nil, false
	end
	if batch.units <= 0 then
		return string.format(
			Text("buy_goblin_no_margin"),
			Agio.Money.FormatCompact(batch.netTarget)
		), false
	end
	local warning = QuoteWarning(selectedItem, batch.units, batch.cost)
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
---@param selectedItem table|nil
---@param offer table|nil the highlighted row
---@param typed number the number in the quantity field
---@return string|nil summary, boolean warned
local function SelectionSummary(selectedItem, offer, typed)
	if not (selectedItem and offer) then
		return nil, false
	end
	local offers = selectedItem.offers or {}
	local BV = Agio.MODULES.BuyValidation
	local unit = BV.QtyUnit(selectedItem)
	-- The quote is what the row's Comprar buys (BV.ClickQuote): one listing per click in stacks mode, not the plan total.
	local wanted = typed > 0 and tostring(typed) or ""
	local ceiling = math.floor(tonumber(offer.unitPrice or offer.price) or 0)
	local qty, cost = BV.ClickQuote(selectedItem, offer, offers, wanted, unit, ceiling)
	if not qty or qty <= 0 then
		return nil, false
	end
	local warning = QuoteWarning(selectedItem, qty, cost)
	-- A quote with a quantity always has a cost (ClickQuote); the guard only narrows the type for the language server.
	local text = string.format(Text("buy_row_quote"), qty, Agio.Money.FormatCompact(cost or 0))
	return text .. (warning or ""), warning ~= nil
end

---@class AgioBuyOffersRefreshButton: Button
---@field _label FontString
---@field _icon Texture
---@field _keyBadge Frame
---@field _keyText FontString
---@field _tooltip string

--- The parts of the two lines the Buy view reads and drives.
---@class AHBuyFlipBar
---@field frame Frame the summary bar
---@field summary FontString its line
---@field refreshButton AgioBuyOffersRefreshButton
---@field LotSummary fun(batch: table|nil, selectedItem: table|nil): string|nil, boolean
---@field SelectionSummary fun(selectedItem: table|nil, offer: table|nil, typed: number): string|nil, boolean
---@field Paint fun(warned: boolean) the colours of the bar
---@field LayoutHint fun() fits the legend beside the button
---@field SetStale fun(stale: boolean)
---@field IsStale fun(): boolean
---@field SetBusy fun(isBusy: boolean, immediate: boolean|nil)
---@field IsDimmed fun(): boolean

---@param center Frame the offers column
---@param hint Frame the hint line, already placed by the Buy view
---@return AHBuyFlipBar
function BuyFlipBar.Create(center, hint)
	local Theme = Agio.Theme

	-- Integrated Flip Radar bar: a single line (the buy button is the row's own Comprar, like the primary click)
	local flipBar = CreateFrame("Frame", nil, center)
	flipBar:SetHeight(22)
	flipBar:SetPoint("TOPLEFT", hint, "BOTTOMLEFT", 0, -8)
	flipBar:SetPoint("TOPRIGHT", hint, "BOTTOMRIGHT", 0, -8)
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
	local flipLegend = Theme.CreateText(hint, "muted", 10)
	flipLegend:SetPoint("LEFT", hint, "LEFT", 0, 0)
	flipLegend:SetJustifyH("LEFT")
	flipLegend:SetWordWrap(true)
	flipLegend:SetSpacing(LEGEND_LINE - 11)
	flipLegend:SetText(Text("buy_legend"))

	-- Reason shown beside the dimmed refresh button while the client is not taking requests (#219).
	local busyReason = Theme.CreateText(hint, "small", "warn")
	busyReason:SetPoint("LEFT", hint, "LEFT", 0, 0)
	busyReason:SetJustifyH("LEFT")
	busyReason:SetWordWrap(true)
	busyReason:SetText(Text("offers_busy_reason"))
	busyReason:Hide()

	-- "Actualizar ofertas" (prototype ah.js): above the offers table, on the click-legend line, right aligned with the
	-- table. It reloads only the selected item's offers through the same refresh service as the R key (R key hint on the
	-- button); the title bar has no R button. When the offers are stale the button blinks in the theme's red.
	local offersRefreshBtn = CreateFrame("Button", nil, hint) --[[@as AgioBuyOffersRefreshButton]]
	offersRefreshBtn:SetHeight(24)
	offersRefreshBtn:SetPoint("RIGHT", hint, "RIGHT", 0, 0)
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
	local offersDimmed = false
	local dimPending = false
	local dimToken = 0
	local function ApplyDimmed(dim)
		offersDimmed = dim == true
		offersRefreshBtn:SetAlpha(offersDimmed and DIM_ALPHA or 1)
		busyReason:SetShown(offersDimmed)
		flipLegend:SetShown(not offersDimmed)
	end

	offersRefreshBtn:SetScript("OnClick", function()
		-- A click while dimmed (client busy/throttled) must not cancel a parked request or send a duplicate (#219).
		local Gate = Agio.AH and Agio.AH.Gate
		if offersDimmed or (Gate and Gate.HasWaitingUser and Gate.HasWaitingUser() and Gate.WaitReason and Gate.WaitReason() ~= nil) then
			Agio.Log("debug", "ah.buy", "offers_refresh.ignored_busy", "Refresh click ignored while the auction house is busy")
			return
		end
		local Refresh = Agio.AH and Agio.AH.Refresh
		if Refresh and type(Refresh.RequestRefresh) == "function" then
			Refresh.RequestRefresh(Agio.Enums.RefreshSource.BUTTON)
		else
			Agio.Log("warn", "ah.buy", "offers_refresh.missing", "The offers refresh service is not loaded")
		end
	end)
	-- The legend takes the room the button leaves and wraps (.ah-lgrow); the line grows with it.
	local function LayoutHint()
		local room = (hint:GetWidth() or 0) - (offersRefreshBtn:GetWidth() or 0) - 10
		if room <= 0 then
			return
		end
		flipLegend:SetWidth(room)
		busyReason:SetWidth(room)
		local activeText = offersDimmed and busyReason or flipLegend
		local lines = math.max(1, math.floor((activeText:GetStringHeight() or 0) / LEGEND_LINE + 0.5))
		hint:SetHeight(math.max(24, lines * LEGEND_LINE + 6))
	end
	hint:SetScript("OnSizeChanged", LayoutHint)
	LayoutHint()
	local offersStale = false

	local function SetBusy(isBusy, immediate)
		if not isBusy then
			dimPending = false
			dimToken = dimToken + 1
			if offersDimmed then
				ApplyDimmed(false)
				LayoutHint()
			end
			return
		end
		if offersDimmed then
			dimPending = false
			return
		end
		if immediate or not (_G.C_Timer and type(_G.C_Timer.After) == "function") then
			dimPending = false
			dimToken = dimToken + 1
			ApplyDimmed(true)
			LayoutHint()
			return
		end
		-- Keep the active anti-flicker timer running when SyncBusy polls again (#219).
		if dimPending then
			return
		end
		dimPending = true
		dimToken = dimToken + 1
		local myToken = dimToken
		_G.C_Timer.After(DIM_DELAY_SEC, function()
			if myToken ~= dimToken then
				return
			end
			dimPending = false
			local Gate = Agio.AH and Agio.AH.Gate
			if not Gate or not Gate.WaitReason or Gate.WaitReason() ~= nil then
				ApplyDimmed(true)
				LayoutHint()
			end
		end)
	end

	-- Keep the refresh button in sync with the client readiness while the hint line is shown.
	if Agio.Events and Agio.Events.On then
		Agio.Events.On("AH_THROTTLE_READY", function()
			SetBusy(false)
		end)
	end
	local syncArmed = false
	local function SyncBusy()
		if not hint:IsShown() then
			syncArmed = false
			SetBusy(false)
			return
		end
		local Gate = Agio.AH and Agio.AH.Gate
		local waiting = Gate and Gate.WaitReason and Gate.WaitReason() ~= nil
		SetBusy(waiting == true)
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			syncArmed = true
			_G.C_Timer.After(0.25, function()
				if syncArmed then
					SyncBusy()
				end
			end)
		end
	end
	hint:HookScript("OnShow", function()
		if not syncArmed then
			SyncBusy()
		end
	end)
	hint:HookScript("OnHide", function()
		syncArmed = false
		SetBusy(false)
	end)

	---@type AHBuyFlipBar
	local flip = {
		frame = flipBar,
		summary = flipSummary,
		refreshButton = offersRefreshBtn,
		LotSummary = LotSummary,
		SelectionSummary = SelectionSummary,
		LayoutHint = LayoutHint,
		SetBusy = SetBusy,
		IsDimmed = function()
			return offersDimmed
		end,
		-- Emerald for a normal batch; the whole bar turns red with a warning (the price over the limit, or the wallet share) so
		-- it is visible without reading the line.
		Paint = function(warned)
			local bg, edge = Agio.UI.OfferGrid.AdvisorBarColors(warned)
			Agio.Theme.Color(flipBg, "fill", bg[1], bg[2], bg[3], bg[4] or 0.13)
			Agio.Theme.Color(flipBorderTop, "line", edge[1], edge[2], edge[3], edge[4] or 0.85)
		end,
		-- The refresh button blinks until the list is current again.
		SetStale = function(stale)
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
		end,
		IsStale = function()
			return offersStale
		end,
	}
	return flip
end

return BuyFlipBar
