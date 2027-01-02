local Agio = _G.Agio or {}
_G.Agio = Agio

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		ah_window_title = { es = "Casa de Subastas", en = "Auction House" },
		ah_tab_buy = { es = "Comprar", en = "Buy" },
		ah_group_trade = { es = "Comerciar", en = "Trade" },
		ah_group_tools = { es = "Herramientas", en = "Tools" },
		ah_tab_sell = { es = "Vender", en = "Sell" },
		ah_tab_sniper = { es = "Sniper", en = "Sniper" },
		ah_tab_auctions = { es = "Mis Subastas", en = "My Auctions" },
		ah_tab_auctions_rail = { es = "Mías", en = "Mine" },
		ah_native_tip = { es = "Mostrar la casa de subastas de WoW", en = "Show the WoW Auction House" },
		ah_native_toast = {
			es = "Mostrar la casa de subastas de WoW: Agio se oculta",
			en = "Show the WoW Auction House: hiding Agio",
		},
		ah_return_tip = { es = "Volver a Agio", en = "Back to Agio" },
		menu_browse = { es = "Ver subasta", en = "Browse Auction House" },
		menu_tag_sync = { es = "SYNC", en = "SYNC" },
		ah_loading = { es = "Cargando...", en = "Loading..." },
		ah_reagent_open_ah = {
			es = "Abre la casa de subastas para buscar los materiales.",
			en = "Open the Auction House to search for the materials.",
		},
		-- Browse mode (Ver subasta): the same window with no auction house open, the known prices only.
		ah_tab_prices = { es = "Precios", en = "Prices" },
		browse_source_sync = { es = "Precios de Agio Sync · %s", en = "Prices from Agio Sync · %s" },
		browse_source_scan = { es = "Tu último escaneo: %s", en = "Your last scan: %s" },
		browse_age_unknown = { es = "sin fecha", en = "no date" },
		browse_scan_never = { es = "nunca", en = "never" },
		footer_last_scan = { es = "Último escaneo: %s", en = "Last scan: %s" },
		browse_refused_ah_open = {
			es = "La casa de subastas ya está abierta.",
			en = "The Auction House is already open.",
		},
	})
end

--- The Auction House window frame (BuildFrame): the window's own hooks on top of its frame.
---@class AHFrameWindow: Frame
---@field titleReserve number|nil the room kept at the right of the title bar
---@field RelayoutShell fun(self: AHFrameWindow)|nil
---@field UpdateHelpButton fun(self: AHFrameWindow)|nil
---@field titleBar Frame the title bar
---@field titlebar Frame the shell's title bar
---@field titleText FontString the shell's title text
---@field closeButton Button the shell's close button
---@field nativeButton Button|nil the shell's native window button
---@field nav AgioThemeNavBar|nil the side bar or icon rail in side/rail mode (Theme.Nav)
---@field footerBar Frame the footer strip (the bottom tabs or the gold strip)
---@field _persistLayout function|nil the window's own layout save (the drag stop saves it)
---@field _updateGold fun()|nil refreshes the gold text of the bottom strip
---@field _activeSection string|nil
---@field _agioSections table[]|nil
---@field helpButton Button|nil
---@field tourParts table the frames of the guided tour's zones (UI/Tours): fullScan, status, source, lists, buy, side
---@field tourSection fun(): string|nil the tour section of the window now ("buy_browse" in browse mode, else nil: the tab's section)
---@field _loadingBar Frame the test hook of the Auction House loading bar
---@field _fullScanBtn Button the test hook of the Full Scan button
---@field _viewOf fun(key: string): Frame|nil the test hook of a tab's view
---@field _browseHooks { native: Button, fullScan: Button, tabs: table<string, Button>, sourceLine: FontString|nil, sideChart: Frame, body: Frame, vSplit1: Frame, vSplit2: Frame }
---  the test hook of the browse mode: the controls it hides, the data-source line, the price panel, the content frame and the two dividers
---@field _setLoading fun(active: boolean, text: string|nil, current: number|nil, max: number|nil)

--- The Blizzard Auction House frame the addon hooks once to close its own window with it.
---@class AHBlizzardFrame: AuctionHouseFrameWidget
---@field _twCloseHooked boolean|nil

local AHFrame = {}
Agio.UI.AHFrame = AHFrame

local mainFrame = nil
-- The creators of the lazily built views (sell, auctions, sniper), set by BuildFrame; the post-login prewarm uses them.
local ensureViews = nil
local userSwitchedToBlizz = false

-- True while the window browses (Ver subasta): no auction house is open and the prices are those of Agio Sync.
local function InBrowse()
	return Agio.AH.IsBrowse()
end

-- When the current browse session opened (NowMs), nil outside one: its close logs how long it lasted.
local browseOpenedAt = nil

local function CurrentPlayerCopper()
	if type(_G.GetMoney) == "function" then
		return _G.GetMoney() or 0
	end
	return 0
end

local function NowMs()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return 0
end

-- Full Scan texts of the window (the strings are registered by UI/FullScanStatus.lua).
local function FullScanText(key, ...)
	return Agio.Strings.T("fullscan", key, ...)
end

local function BuildFrame()
	if mainFrame or not _G.CreateFrame then
		return mainFrame
	end
	local buildStartMs = NowMs()
	local Theme = Agio.Theme
	local FullScanStatus = Agio.UI.FullScanStatus

	local f
	-- The browse status text of the title bar (titleExtra below fills it; see LayoutSourceLine).
	local sourceLine = nil ---@type FontString|nil
	f = Theme.Window.Create({
		key = "ah",
		name = "AgioAHFrame",
		title = Agio.Strings.T("ah", "ah_window_title"),
		header = false,
		nav = false,
		native = {
			tip = Agio.Strings.T("ah", "ah_native_tip"),
			onClick = function()
				userSwitchedToBlizz = true
				f:Hide()
				Agio.Kit.Notify(Agio.Strings.T("ah", "ah_native_toast"), "info")
				Agio.AH.Api.RestoreBlizzardFrame()
			end,
		},
		titleExtra = function(extra)
			sourceLine = Theme.CreateText(extra, "muted", 11)
			sourceLine:SetPoint("RIGHT", extra, "RIGHT", 0, 0)
			sourceLine:Hide()
		end,
		onClose = function()
			-- A browse window opens no auction house to close.
			if InBrowse() then
				return
			end
			Agio.AH.Api.RestoreBlizzardFrame()
			Agio.AH.Api.CloseAuctionHouse()
		end,
	}) ---@cast f AHFrameWindow
	-- Hidden from the start: the window is built ahead of time (prewarm) and must never show by itself, even when a later
	-- step of the build fails.
	f:Hide()
	local top = f.titlebar
	local nativeBtn = f.nativeButton --[[@as Button]]
	-- Browse mode only: where the prices come from and how old they are. It is the prototype's titleExtra: it sits at the
	-- right of the title bar, and the title centres in the room left of it (f.titleReserve). The shell builds the slot
	-- (the definition below fills it), and LayoutSourceLine sets the reserve.
	local TITLE_SOURCE_GAP = 12 -- the room the title keeps between its centre and the status text

	-- The window's content padding, column gap and header band, from the variation tokens (prototype --pad, --gap and .hd).
	local PAD = Theme.Num("pad") or 18
	local COL_GAP = Theme.Num("gap") or 14
	local COL_TOP = Theme.Heading.Metrics().height -- under the page heading: the containers start at the same line in every tab
	-- The side panel's room at the window's right: the window's edge (the aside is never a floating card).
	local ASIDE_INSET = 1
	local FOOTER_BAND_H = 38
	local FOOTER_INSET = FOOTER_BAND_H + 1 -- the footer sits 1 px inside the window's bottom edge

	-- The window's size and place are kept per mode: the normal mode's under windowLayout.ah, browse mode's under
	-- windowLayout.ahView (Theme.Window.UseLayout). The layout follows the mode each time the window is shown and each time its
	-- mode is applied; UseLayout does nothing while the window has the layout of the mode, so nothing is saved or moved by it.
	local LAYOUT_NORMAL, LAYOUT_BROWSE = "ah", "ahView"
	local function SyncLayout()
		Theme.Window.UseLayout(f, InBrowse() and LAYOUT_BROWSE or LAYOUT_NORMAL)
	end

	local body = CreateFrame("Frame", nil, f)
	body:SetPoint("TOPLEFT", PAD, -Agio.Theme.TitleBar.Bottom())
	body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, FOOTER_INSET + PAD)

	local sideChart = Agio.UI.SideChartPanel.Create(body)
	sideChart:SetWidth(280)
	-- The aside runs from under the title bar down to the footer, against the window's right edge, and is the same
	-- container in Buy, Sell and Sniper (prototype .aside: colour-mixed fill and a 1 px left rule).
	Theme.Paint(sideChart, "aside")
	-- The Sniper's aside (the prototype's summary and best deal): the same container and anchors as the aside above, shown only in
	-- the Sniper tab. SniperView fills it.
	local sniperAside = CreateFrame("Frame", nil, body)
	sniperAside:SetWidth(280)
	Theme.Paint(sniperAside, "aside")
	sniperAside:Hide()
	local function PlaceAsides()
		for _, panel in ipairs({ sideChart, sniperAside }) do
			panel:ClearAllPoints()
			panel:SetPoint("TOPRIGHT", f, "TOPRIGHT", -ASIDE_INSET, -Theme.TitleBar.Bottom())
			panel:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -ASIDE_INSET, FOOTER_INSET)
		end
	end
	PlaceAsides()

	-- The purchase flow lives in BuyCoordinator (state per offer) and AHModals (the modals it asks for); the window only
	-- wires them together.
	local Coordinator = Agio.MODULES.BuyCoordinator
	-- Every purchase enters through Agio.AH.Purchase (the one door, see Modules/Buy/Purchase.lua).
	local Purchase = Agio.AH.Purchase
	Agio.UI.AHModals.SetAfterPurchase(function()
		if f._updateGold then f._updateGold() end
	end)
	Coordinator.SetPresenter(Agio.UI.AHModals)
	-- The posting and cancellation door asks its Ask Mode confirmation in the same modal (Agio.AH.Post.Cancel).
	Agio.AH.Post.SetPresenter(Agio.UI.AHModals)

	-- Priority #1: build ONLY BuyView on AH open; SellView, AuctionsView and SniperView are lazy-built on first tab visit.
	local buyView = Agio.UI.BuyView.Create(body, sideChart, Purchase.Execute)
	if Agio.Events and Agio.Events.On then
		-- The gate's safety timeout owns the pending state: a purchase's own timeout releases it. A busy flag another request
		-- raised (a search) leaves an open Ask confirmation alone, so the player's next Confirmar still sends it.
		Agio.Events.On("AH_BUSY_TIMEOUT", function(kind)
			if f:IsShown() and (kind == nil or kind == "commodity" or kind == "bid") then
				Coordinator.Reset()
			end
		end)
	end
	local sellView = nil
	local RefreshNavCounts -- assigned with the side bar
	local auctionsView = nil
	local sniperView = nil

	local MIN_COL1 = 190
	local MIN_COL2 = 300
	local MIN_COL3 = 210
	-- Browse mode, see ComputeBrowseWidths: the list column's default is the prototype's 262 px, and the price panel's frame starts
	-- at x 302 of the window (BROWSE_ASIDE_X), so its content starts at the prototype's 318 (its .aside .in padding of 16 px).
	-- The player can resize the list (browseCol1Ratio); the price panel keeps at least MIN_BROWSE_ASIDE px.
	local BROWSE_LIST_W = 262
	local BROWSE_ASIDE_X = 302
	local MIN_BROWSE_ASIDE = 480
	-- The body is the window less PAD on each side, and the aside is anchored to the window's right edge: its width is the
	-- body less (BROWSE_ASIDE_X - 2 * PAD).
	local BROWSE_CHART_OFFSET = BROWSE_ASIDE_X - 2 * PAD
	-- The columns the player has not moved keep the prototype's widths whatever the window's: 262 px at the left, 280 px for
	-- the aside, the same in Buy, Sell and Sniper.
	local DEFAULT_COL1_W, DEFAULT_COL3_W = 262, 280

	-- The column ratios are the window's layout (windowLayout.ah, read with Config.GetLayout and written with
	-- Config.SaveLayout), kept between 0.15 and 0.45; a missing or junk value reads as nil, the default width. The normal
	-- mode has col1Ratio and col3Ratio; browse mode (Ver subasta) has browseCol1Ratio, its own width for the list.
	local RATIO_MIN, RATIO_MAX = 0.15, 0.45
	local function StoredRatio(field)
		local layout = Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout("ah")
		local value = type(layout) == "table" and tonumber(layout[field]) or nil
		if not value then
			return nil
		end
		return math.max(RATIO_MIN, math.min(RATIO_MAX, value))
	end
	local col1Ratio = StoredRatio("col1Ratio")
	local col3Ratio = StoredRatio("col3Ratio")
	local browseCol1Ratio = StoredRatio("browseCol1Ratio")
	local currentCol1W = DEFAULT_COL1_W
	local currentChartW = DEFAULT_COL3_W

	local function ComputeColumnWidths(totalW)
		local w = math.max(MIN_COL1 + MIN_COL2 + MIN_COL3 + COL_GAP, tonumber(totalW) or 1196)
		local c1 = col1Ratio and math.floor(w * col1Ratio + 0.5) or DEFAULT_COL1_W
		local c3 = col3Ratio and math.floor(w * col3Ratio + 0.5) or DEFAULT_COL3_W
		local maxC1 = w - COL_GAP - MIN_COL2 - c3
		c1 = math.max(MIN_COL1, math.min(c1, maxC1))
		local maxC3 = w - COL_GAP - MIN_COL2 - c1
		c3 = math.max(MIN_COL3, math.min(c3, maxC3))
		return c1, c3
	end

	-- Browse mode (Ver subasta): the list is `listW` when given (the width a drag asks for), else the stored browseCol1Ratio, else
	-- the prototype's 262 px. It is kept between MIN_COL1 and the width that leaves the price panel MIN_BROWSE_ASIDE. The price
	-- panel takes the rest of the body, so the gap between the two panes is the same at any width. Returns the list and the panel.
	local function ComputeBrowseWidths(totalW, listW)
		local w = tonumber(totalW) or 1196
		local c1 = listW or (browseCol1Ratio and math.floor(w * browseCol1Ratio + 0.5)) or BROWSE_LIST_W
		local maxC1 = w - BROWSE_CHART_OFFSET - MIN_BROWSE_ASIDE + BROWSE_LIST_W
		c1 = math.max(MIN_COL1, math.min(c1, maxC1))
		return c1, math.max(0, w - BROWSE_CHART_OFFSET - (c1 - BROWSE_LIST_W))
	end

	-- The pane splitters sit inside the gaps between the three containers: the left column's gap is COL_GAP wide and
	-- the gap before the aside is the window padding. The line stays hidden at rest (the prototype shows no rule) and
	-- lights in the accent while hovered or dragged.
	local function CreateVerticalSplitter(onDrag)
		local handle = CreateFrame("Frame", nil, body)
		handle:SetWidth(COL_GAP)
		handle:EnableMouse(true)
		handle:SetFrameLevel(body:GetFrameLevel() + 50)
		local line = handle:CreateTexture(nil, "ARTWORK")
		line:SetWidth(2)
		line:SetPoint("TOP", 0, -10)
		line:SetPoint("BOTTOM", 0, 10)
		line:Hide()

		local dragging = false
		local visualActive = false
		local function UpdateVisual(active)
			visualActive = active
			if active then
				local acc = Theme.Token("acc")
				Agio.Theme.Color(line, "series", acc[1], acc[2], acc[3], 0.85)
				line:Show()
			else
				line:Hide()
			end
		end
		local function StopDrag()
			if not dragging then return end
			dragging = false
			if handle.UnregisterEvent then
				handle:UnregisterEvent("GLOBAL_MOUSE_UP")
			end
			UpdateVisual(handle:IsMouseOver())
		end
		handle:SetScript("OnEnter", function() UpdateVisual(true) end)
		handle:SetScript("OnLeave", function()
			if not dragging then UpdateVisual(false) end
		end)
		handle:SetScript("OnMouseDown", function(_, btn)
			if btn ~= "LeftButton" then return end
			dragging = true
			if handle.RegisterEvent then
				handle:RegisterEvent("GLOBAL_MOUSE_UP")
			end
			UpdateVisual(true)
		end)
		handle:SetScript("OnMouseUp", StopDrag)
		handle:SetScript("OnHide", StopDrag)
		handle:SetScript("OnEvent", function(_, _, mouseBtn)
			if mouseBtn == nil or mouseBtn == "LeftButton" then
				StopDrag()
			end
		end)
		-- The handle's accent is repainted at once on a palette change, in the state it is in.
		Agio.Theme.OnChange(function() UpdateVisual(visualActive) end)
		handle:SetScript("OnUpdate", function()
			if not dragging then return end
			local scale = body:GetEffectiveScale()
			local leftEdge = body:GetLeft()
			local rightEdge = body:GetRight()
			local totalW = body:GetWidth()
			if not scale or scale <= 0 or not leftEdge or not rightEdge or not totalW or totalW <= 0 then
				return
			end
			local cursorX = (_G.GetCursorPosition() or 0) / scale
			onDrag(cursorX, leftEdge, rightEdge, totalW)
		end)
		return handle
	end

	local vSplit1, vSplit2

	local function ApplyColumnLayout(forceAll)
		local totalW = body:GetWidth() or 1196
		if InBrowse() then
			-- Browse mode (Ver subasta): the list keeps its own width and the price panel takes the rest.
			currentCol1W, currentChartW = ComputeBrowseWidths(totalW)
		else
			currentCol1W, currentChartW = ComputeColumnWidths(totalW)
		end
		local sizing = (not forceAll) and Theme.Window and Theme.Window.IsSizing and Theme.Window.IsSizing(body)
		local sideRoom = currentChartW + ASIDE_INSET
		if not sizing or (sideChart.IsShown and sideChart:IsShown()) then
			sideChart:SetWidth(currentChartW)
		end
		if not sizing or (sniperAside.IsShown and sniperAside:IsShown()) then
			sniperAside:SetWidth(currentChartW)
		end
		local buyShown = not sizing or (buyView and (not buyView.IsShown or buyView:IsShown()))
		if buyShown then
			if buyView.SetColumnWidths then
				buyView:SetColumnWidths(currentCol1W, sideRoom)
			elseif buyView.SetSideWidth then
				buyView:SetSideWidth(sideRoom)
			end
		end
		if sellView and (not sizing or not sellView.IsShown or sellView:IsShown()) then
			sellView:SetColumnWidths(currentCol1W, sideRoom)
		end
		if sniperView and (not sizing or not sniperView.IsShown or sniperView:IsShown()) then
			if sniperView.SetColumnWidths then
				sniperView:SetColumnWidths(currentCol1W, currentChartW + ASIDE_INSET)
			elseif sniperView.SetSideWidth then
				sniperView:SetSideWidth(currentChartW + ASIDE_INSET)
			end
		end
		if vSplit1 then
			vSplit1:SetWidth(COL_GAP)
			vSplit1:ClearAllPoints()
			vSplit1:SetPoint("TOPLEFT", body, "TOPLEFT", currentCol1W, -COL_TOP)
			vSplit1:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", currentCol1W, 0)
		end
		if vSplit2 then
			vSplit2:SetWidth(PAD)
			vSplit2:ClearAllPoints()
			vSplit2:SetPoint("TOPLEFT", body, "TOPLEFT", totalW - currentChartW, -COL_TOP)
			vSplit2:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", totalW - currentChartW, 0)
		end
	end

	vSplit1 = CreateVerticalSplitter(function(cursorX, leftEdge, _, totalW)
		if InBrowse() then
			-- Browse mode: only its own ratio is saved. The ratio is kept in the range StoredRatio restores, so the width the player
			-- sees while dragging is the one ApplyColumnLayout draws after a reload.
			local listW = ComputeBrowseWidths(totalW, cursorX - leftEdge - COL_GAP / 2)
			local ratio = math.max(RATIO_MIN, math.min(RATIO_MAX, listW / totalW))
			if browseCol1Ratio and math.abs(ratio - browseCol1Ratio) < 0.002 then return end
			browseCol1Ratio = ratio
			if Agio.Config and Agio.Config.SaveLayout then
				Agio.Config.SaveLayout("ah", { browseCol1Ratio = browseCol1Ratio })
			end
			ApplyColumnLayout()
			return
		end
		local maxC1 = math.max(MIN_COL1, totalW - COL_GAP - MIN_COL2 - currentChartW)
		local wantW = math.max(MIN_COL1, math.min(maxC1, cursorX - leftEdge - COL_GAP / 2))
		local ratio = wantW / totalW
		if col1Ratio and math.abs(ratio - col1Ratio) < 0.002 then return end
		col1Ratio = ratio
		if Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah", { col1Ratio = col1Ratio })
		end
		ApplyColumnLayout()
	end)

	vSplit2 = CreateVerticalSplitter(function(cursorX, leftEdge, _, totalW)
		local maxC3 = math.max(MIN_COL3, totalW - COL_GAP - MIN_COL2 - currentCol1W)
		local wantW = math.max(MIN_COL3, math.min(maxC3, totalW + PAD / 2 - (cursorX - leftEdge)))
		local ratio = wantW / totalW
		if col3Ratio and math.abs(ratio - col3Ratio) < 0.002 then return end
		col3Ratio = ratio
		if Agio.Config and Agio.Config.SaveLayout then
			Agio.Config.SaveLayout("ah", { col3Ratio = col3Ratio })
		end
		ApplyColumnLayout()
	end)

	local function EnsureSellView()
		if sellView then
			return sellView
		end
		local t0 = NowMs()
		sellView = Agio.UI.SellView.Create(body, sideChart, Purchase.Execute)
		sellView.OnCountChanged = function() RefreshNavCounts() end
		if sellView then
			sellView:SetColumnWidths(currentCol1W, currentChartW + ASIDE_INSET)
		end
		if sniperView then
			if sniperView.SetColumnWidths then
				sniperView:SetColumnWidths(currentCol1W, currentChartW + ASIDE_INSET)
			elseif sniperView.SetSideWidth then
				sniperView:SetSideWidth(currentChartW + ASIDE_INSET)
			end
		end
		Agio.Log("info", "ah", "ahframe.lazy.sell", "SellView lazy-built", nil, math.floor((NowMs() - t0) + 0.5))
		return sellView
	end

	local function EnsureAuctionsView()
		if auctionsView then
			return auctionsView
		end
		local t0 = NowMs()
		auctionsView = Agio.UI.AuctionsView.Create(body) --[[@as AuctionsViewFrame]]
		auctionsView.OnCountChanged = function() RefreshNavCounts() end
		Agio.Log("info", "ah", "ahframe.lazy.auctions", "AuctionsView lazy-built", nil, math.floor((NowMs() - t0) + 0.5))
		return auctionsView
	end

	local function EnsureSniperView()
		if sniperView then
			return sniperView
		end
		local t0 = NowMs()
		sniperView = Agio.UI.SniperView.Create(body, sideChart, Purchase.Execute, sniperAside)
		if sniperView and sniperView.SetColumnWidths then
			sniperView:SetColumnWidths(currentCol1W, currentChartW + ASIDE_INSET)
		end
		Agio.Log("info", "ah", "ahframe.lazy.sniper", "SniperView lazy-built", nil, math.floor((NowMs() - t0) + 0.5))
		return sniperView
	end

	ensureViews = { sell = EnsureSellView, auctions = EnsureAuctionsView, sniper = EnsureSniperView }

	body:SetScript("OnSizeChanged", function()
		ApplyColumnLayout(false)
	end)
	if Theme.Window and Theme.Window.OnSizingEnd then
		Theme.Window.OnSizingEnd(f, function()
			ApplyColumnLayout(true)
		end)
	end
	ApplyColumnLayout(true)

	if Agio.Events and Agio.Events.On then
		Agio.Events.On("AH_LAYOUT_RESET", function()
			col1Ratio = StoredRatio("col1Ratio")
			col3Ratio = StoredRatio("col3Ratio")
			browseCol1Ratio = StoredRatio("browseCol1Ratio")
			ApplyColumnLayout()
		end)
	end

	-- The footer bar is always inside the window: Full Scan, its progress bar and the gold. The tab row holds the tabs: in the
	-- footer, or hanging below the window when the skin has no footer band.
	local bottom = CreateFrame("Frame", nil, f)
	-- Prototype .ft: the footer band is side-coloured with a 1 px top rule in tbline.
	Theme.Paint(bottom, "footer")
	-- The skin decides where the tabs live: in the footer itself (Agio: the row is the footer) or in a strip below the window.
	-- Each skin's row is made once (rowOf); a live skin change moves the tabs to it.
	local rowOf = {}
	local function RowForActive()
		local key = Agio.Theme.ActiveKey()
		if rowOf[key] == nil then
			rowOf[key] = Agio.Theme.Tabs.Row(f, bottom)
		end
		return rowOf[key]
	end
	local tabRow = RowForActive()
	Agio.Theme.Tabs.Layout(f, tabRow, bottom, FOOTER_BAND_H)
	f.footerBar = bottom


	-- The R blink (the list on screen is out of date). staleTab is the tab whose list was marked; leaving that tab stops
	-- the blink (tab_changed), and coming back re-evaluates the mark (it blinks again while the list is still stale).
	local listStaleOn = false
	local staleTab = nil

	-- `reason` is why the blink starts (the stale reason: the list is out of date, or the tab came back to a stale list).
	local function ShowStaleLook(reason)
		Agio.Log("info", "ah", "list.blink.start", "The offers refresh button blinks: the list on screen is out of date",
			{ reason = reason })
		if buyView then
			buyView:SetOffersStale(true)
		end
	end

	local function StopStaleLook(reason)
		listStaleOn = false
		if buyView then
			buyView:SetOffersStale(false)
		end
		Agio.Log("info", "ah", "list.blink.stop", "The offers refresh button stops blinking: the list on screen is current",
			{ reason = reason })
	end

	local activeTab = "buy"
	local tabButtons = {}
	local navBar = nil
	local navActive = false
	-- The landing mark of a posting (#199): once a posting lands, "Mis Subastas" blinks (Motion.SetAttention) until its tab is
	-- opened or the window closes. The mark is laid on the entry as the navigation lays it out now: a layout change moves it,
	-- and a layout with no button stops it, so it is never left on a place that is not there.
	local saleMarkPending = false
	local saleMarkButton = nil
	-- The entry of "Mis Subastas" as it is laid out now: its aim (the posting flight lands there), its button, and its label when
	-- the label shows (nil for the bar or the tab row, which have no entry button on screen).
	local function AuctionsEntry()
		if navActive and navBar then
			local btn = navBar:ButtonFor("auctions")
			if btn and btn:IsVisible() then
				local aim = (btn._count and btn._count:IsShown()) and btn._count or btn
				local label = (btn._label and btn._label:IsVisible()) and btn._label or nil
				return aim, btn, label
			end
			return navBar, nil, nil
		end
		local tab = tabButtons["auctions"]
		if tab and tab:IsVisible() then
			local label = (tab._label and tab._label:IsVisible()) and tab._label or nil
			return tab, tab, label
		end
		return tabRow, nil, nil
	end
	-- Lays the mark on the entry now, or takes it off: it stays only while a posting is pending, its tab is not open and the
	-- window is shown. The label's text blinks; an entry without a visible label blinks as a whole.
	local function SyncSaleMark()
		local _, button, label = AuctionsEntry()
		local wanted = saleMarkPending and activeTab ~= "auctions" and f:IsShown() and button ~= nil
		if not wanted then
			if saleMarkButton then
				Agio.Motion.SetAttention(saleMarkButton, false)
				saleMarkButton = nil
			end
			return
		end
		if saleMarkButton and saleMarkButton ~= button then
			Agio.Motion.SetAttention(saleMarkButton, false)
		end
		saleMarkButton = button
		Agio.Motion.SetAttention(button, true, label and { part = "text", label = label } or { part = "all" })
	end
	-- A posting landed: the mark starts, unless its tab is the one on screen (the player is looking at it already).
	local function OnSaleLanded()
		if activeTab == "auctions" then
			return
		end
		saleMarkPending = true
		SyncSaleMark()
	end
	-- The mark ends: its tab was opened, or the window closed.
	local function ClearSaleMark()
		saleMarkPending = false
		SyncSaleMark()
	end
	-- The pane splitters follow the tab and the mode: the Buy and Sell tabs have the list's divider, and the normal mode has the
	-- offers divider too. Browse mode (Ver subasta) shows only the list's divider, which sizes the list and the price panel. The
	-- Auctions tab has no splitters. SelectTab and ApplyMode both call it, so a switch of mode shows them at once.
	local function ApplySplitterVisibility()
		local browse = InBrowse()
		local showCols = browse or activeTab ~= "auctions"
		if vSplit1 then vSplit1:SetShown(showCols) end
		if vSplit2 then vSplit2:SetShown(showCols and not browse) end
	end
	local function SelectTab(key)
		-- Browse mode has the Buy tab only: the other tabs are hidden, so none of them is selected.
		if InBrowse() then
			key = "buy"
		end
		Coordinator.Reset()
		-- The reset dropped any quote: its Ask Mode confirmation (if open) goes with it.
		Coordinator.CloseAskModal("tab_changed")
		-- The Sniper keeps scanning in its own tab while another tab is on screen: the gate serialises its requests with
		-- the other tabs' ones, so leaving it neither stops nor restarts it.
		if key ~= activeTab then
			-- A parked browsing or undercut query belongs to the tab it was started in: it is dropped, never sent later.
			buyView:CancelParkedQuery("tab_changed")
			if auctionsView then auctionsView:CancelParkedQuery("tab_changed") end
			if sellView then sellView:CancelParkedQuery("tab_changed") end
			if listStaleOn and staleTab == activeTab then
				StopStaleLook("tab_changed")
			end
		end
		local tabChanged = key ~= activeTab
		activeTab = key
		if key == "auctions" then
			-- Any route to the tab (click, key or code) opens it: the landing mark of its entry ends here.
			ClearSaleMark()
		end
		f._activeSection = key
		if staleTab and key == staleTab and not listStaleOn and Agio.AH.Buy.IsListStale() then
			listStaleOn = true
			ShowStaleLook("tab_returned")
		end
		if key == "sell" then
			EnsureSellView()
		elseif key == "auctions" then
			EnsureAuctionsView()
		elseif key == "sniper" then
			EnsureSniperView()
		end
		buyView:SetShown(key == "buy")
		if sellView then sellView:SetShown(key == "sell") end
		if sniperView then sniperView:SetShown(key == "sniper") end
		if auctionsView then auctionsView:SetShown(key == "auctions") end
		-- The player changed tab in the open window: the tab's view fades in (alpha only); the window's own fade covers its opening.
		if tabChanged and f and f:IsShown() then
			local shownView = (key == "buy" and buyView) or (key == "sell" and sellView) or (key == "sniper" and sniperView)
				or (key == "auctions" and auctionsView) or nil
			if shownView then
				Agio.Motion.Reveal(shownView, 0.22)
			end
		end
		local showCols = (key ~= "auctions")
		-- The tab owns the panel's visibility: a later Refresh must not show it over a tab without the columns.
		-- Buy and Sell share the price panel; the Sniper has its own summary (sniperAside).
		local showPriceAside = key == "buy" or key == "sell"
		if sideChart.SetHostAllowed then
			sideChart:SetHostAllowed(showPriceAside)
		else
			sideChart:SetShown(showPriceAside)
		end
		sniperAside:SetShown(key == "sniper")
		ApplySplitterVisibility()
		if showCols then
			ApplyColumnLayout()
		end

		for k, btn in pairs(tabButtons) do
			Theme.SetTabActive(btn, k == key)
		end
		if navActive and navBar then
			navBar:SetActive(key)
		end
		if key == "buy" then
			buyView:Refresh()
		elseif key == "sell" and sellView then
			sellView:Refresh()
		elseif key == "sniper" and sniperView then
			sniperView:Refresh()
		elseif key == "auctions" and auctionsView then
			auctionsView:Refresh()
		end
		if f.RelayoutShell then
			f:RelayoutShell()
		end
		Theme.Text.OnContainerShown(f)
		if Agio.Tour and Agio.Tour.NotifySection then
			Agio.Tour.NotifySection(f)
		end
	end

	local tabDefs = {
		{ key = "buy", labelKey = "ah_tab_buy", icon = "cart", group = "ah_group_trade" },
		{ key = "sell", labelKey = "ah_tab_sell", icon = "tag", group = "ah_group_trade" },
		{ key = "sniper", labelKey = "ah_tab_sniper", icon = "target", group = "ah_group_tools" },
		{ key = "auctions", labelKey = "ah_tab_auctions", railKey = "ah_tab_auctions_rail", icon = "gavel", group = "ah_group_tools" },
	}
	f._activeSection = activeTab
	f._agioSections = {
		{ id = "buy", icon = "cart" },
		{ id = "sell", icon = "tag" },
		{ id = "sniper", icon = "target" },
		{ id = "auctions", icon = "gavel" },
	}
	local prevTab = nil
	for i = 1, #tabDefs do
		local def = tabDefs[i]
		local label = Agio.Strings.T("ah", def.labelKey)
		local b = Theme.Button.CreateTab(tabRow, label, nil, 37, function() SelectTab(def.key) end, { position = "bottom" })
		if prevTab then
			b:SetPoint("TOPLEFT", prevTab, "TOPRIGHT", 2, 0)
		else
			b:SetPoint("TOPLEFT", tabRow, "TOPLEFT", 10, -1)
		end
		tabButtons[def.key] = b
		prevTab = b
	end

	-- The section navigation of the shell (layout D8): in side and rail mode the tool buttons leave the footer (Full Scan and
	-- the gold stay) and Theme.Nav draws the sections on the left. The nav switches the same views.
	local function BuyNavLabel()
		return Agio.Strings.T("ah", InBrowse() and "ah_tab_prices" or "ah_tab_buy")
	end
	local function SyncNavVisibility()
		if not navBar then
			return
		end
		for i = 1, #tabDefs do
			local btn = navBar._buttons[i]
			if btn then
				btn:SetShown(not InBrowse() or tabDefs[i].key == "buy")
			end
		end
		SyncSaleMark()
	end
	-- The counts of the side bar (the prototype's Vender and Mis Subastas): the items ready to sell and the active auctions.
	local function SellCount()
		local known = sellView and sellView.SellableCount and sellView:SellableCount()
		if known then
			return known
		end
		local n = 0
		for _, it in ipairs(Agio.AH.Post.ScanSellableBags()) do
			local hidden = Agio.Config.IsSellItemHidden(it.id)
			if (it.bagQty or 0) > 0 and not hidden and not (Agio.BagLock and Agio.BagLock.IsLocked(it.id)) then
				n = n + 1
			end
		end
		return n
	end
	local function AuctionCount()
		local owned = Agio.MODULES.OwnedAuctions
		return owned and #owned.Filter(Agio.AH.Query.GetOwnedList(), "active") or 0
	end
	local NAV_COUNT = { sell = SellCount, auctions = AuctionCount }
	RefreshNavCounts = function()
		if navBar and navActive and not InBrowse() then
			navBar:Layout()
		end
		SyncSaleMark()
	end

	local function SyncNav(mode)
		if mode == "tabs" then
			if navBar then
				navBar:Hide()
			end
			navActive = false
			SyncSaleMark()
			return false
		end
		if not navBar then
			local sections = {}
			for i = 1, #tabDefs do
				local def = tabDefs[i]
				local labelFn
				if def.key == "buy" then
					labelFn = BuyNavLabel
				else
					labelFn = function() return Agio.Strings.T("ah", def.labelKey) end
				end
				local railFn = def.railKey and function() return Agio.Strings.T("ah", def.railKey) end or nil
				sections[i] = { id = def.key, label = labelFn, rail = railFn, icon = def.icon, count = NAV_COUNT[def.key],
					group = function() return Agio.Strings.T("ah", def.group) end }
			end
			navBar = Theme.Nav.Create(f, sections, mode, activeTab, function(key) SelectTab(key) end)
			f.nav = navBar
		else
			navBar:SetMode(mode)
			navBar:SetActive(activeTab)
		end
		navActive = true
		navBar:Show()
		SyncNavVisibility()
		SyncSaleMark()
		return true
	end

	-- A posting flies to "Mis Subastas" in every navigation mode (#256, #172): in side/rail it lands on the nav entry (or its
	-- counter when shown, falling back to the bar), and in the default tabs mode it lands on the tab button (falling back to
	-- the tab row). A landing starts the entry's mark (#199), which stays until its tab opens or the window closes.
	Agio.UI.SaleMotion.SetTarget(function()
		return (AuctionsEntry())
	end)
	Agio.UI.SaleMotion.SetLanded(OnSaleLanded)

	-- The Sniper tab breathes while its engine scans, even when another tab is on screen: the tab remains visible in the
	-- shared tab row. Motion never dims the button or its label; it only pulses an ADD overlay.
	local sniperPulse = Agio.MODULES and Agio.MODULES.SniperEngine
	local sniperTabBtn = tabButtons["sniper"]
	if sniperPulse and sniperTabBtn and type(sniperPulse.OnUpdate) == "function"
		and Agio.Motion and type(Agio.Motion.SetPulse) == "function" then
		local function SyncSniperPulse()
			Agio.Motion.SetPulse(sniperTabBtn, sniperPulse.IsActive and sniperPulse.IsActive() or false)
		end
		sniperPulse.OnUpdate(SyncSniperPulse)
		SyncSniperPulse()
	end

	-- Fixed slots of the footer (prototype `.ah-foot`): the Full Scan button (136 px), the progress bar and its text, and
	-- the gold (96 px, right aligned). A changing status text or gold value never moves the other slots.
	local FULL_SCAN_W = 136
	local GOLD_SLOT_W = 96
	local GOLD_INSET = 10
	local BAR_SLOT_W = 420
	local goldText = Theme.CreateText(bottom, "muted", 11)
	goldText:SetWidth(GOLD_SLOT_W)
	goldText:SetJustifyH("RIGHT")
	goldText:SetPoint("RIGHT", -GOLD_INSET, 0)
	-- The amount is the prototype's money() (Money.FormatCompact): gold alone from 1.000 g up, "12g 40s" below.
	local function UpdateGold()
		Theme.FitText(goldText, Agio.Money.FormatCompact(CurrentPlayerCopper()), GOLD_SLOT_W)
	end
	Theme.OnFontsChanged(UpdateGold)

	-- Full Scan button (prototype .ah-foot > .bt.sm: 136 x 24, sync icon and 12 px text); the right-hand group of the
	-- footer (Full Scan, progress slot, gold) starts 672 px from the footer's right edge, as the prototype places it.
	local fullScanBtn = Theme.Button.Create(bottom, {
		text = Agio.Strings.T("fullscan", "button_idle"),
		width = FULL_SCAN_W,
		height = 24,
		variant = "small",
	})
	fullScanBtn._twPinnedWidth = FULL_SCAN_W
	fullScanBtn:SetWidth(FULL_SCAN_W)
	fullScanBtn:SetPoint("RIGHT", bottom, "RIGHT", -(GOLD_INSET + GOLD_SLOT_W + 10 + BAR_SLOT_W + 10), 0)
	fullScanBtn._label:ClearAllPoints()
	fullScanBtn._label:SetPoint("CENTER", fullScanBtn, "CENTER", 11, 0)
	local fullScanIcon = fullScanBtn:CreateTexture(nil, "ARTWORK")
	fullScanIcon:SetSize(16, 16)
	fullScanIcon:SetPoint("RIGHT", fullScanBtn._label, "LEFT", -6, 0)
	Theme.Icons.Bind(fullScanIcon, "sync", "text")
	fullScanBtn:SetAlpha(1)
	-- The client sends OnEnter and OnLeave to a disabled button only with this: the tooltip shows while the button waits.
	fullScanBtn:SetMotionScriptsWhileDisabled(true)

	-- The progress slot of the footer (prototype .ah-prog: 420 px, the .prog track 160 x 4 and the 12 px label to its
	-- right): the Full Scan status while a scan runs, else the loading of a search, else the last scan's age. It is always
	-- shown (except in browse mode, which has no footer status).
	local TRACK_W = 160
	local TRACK_H = 4
	local TRACK_LABEL_GAP = 8
	local LABEL_W = BAR_SLOT_W - TRACK_W - TRACK_LABEL_GAP
	---@class AgioAHFooterBar: Frame
	---@field _shownText string|nil
	---@field SetIndeterminate fun(self: AgioAHFooterBar, enabled: boolean)
	---@field SetValue fun(self: AgioAHFooterBar, current: number, max?: number)
	---@field SetLabelFitted fun(self: AgioAHFooterBar, text: string, maxWidth: number): string, number|nil
	---@field SetSyncLevel fun(self: AgioAHFooterBar, level: string|nil): number
	---@field Reset fun(self: AgioAHFooterBar)
	local ahLoadingBar = CreateFrame("Frame", nil, bottom) --[[@as AgioAHFooterBar]]
	ahLoadingBar:SetSize(BAR_SLOT_W, TRACK_H)
	ahLoadingBar:SetPoint("LEFT", fullScanBtn, "RIGHT", 10, 0)

	local barTrack = CreateFrame("Frame", nil, ahLoadingBar)
	barTrack:SetSize(TRACK_W, TRACK_H)
	barTrack:SetPoint("LEFT", ahLoadingBar, "LEFT", 0, 0)
	Theme.Paint(barTrack, "progress")

	local barFill = barTrack:CreateTexture(nil, "ARTWORK")
	barFill:SetPoint("TOPLEFT", barTrack, "TOPLEFT", 0, 0)
	barFill:SetPoint("BOTTOMLEFT", barTrack, "BOTTOMLEFT", 0, 0)
	barFill:SetWidth(0)
	barFill:Hide()
	local function PaintBarFill()
		local r, g, b, a = Theme.Get("acc")
		Theme.Color(barFill, "fill", r, g, b, a or 1)
	end
	PaintBarFill()
	if Theme.OnChange then
		Theme.OnChange(PaintBarFill)
	end

	local barLabel = Theme.CreateText(ahLoadingBar, "body", "muted")
	barLabel:SetPoint("LEFT", barTrack, "RIGHT", TRACK_LABEL_GAP, 0)
	barLabel:SetPoint("RIGHT", ahLoadingBar, "RIGHT", 0, 0)
	barLabel:SetJustifyH("LEFT")
	barLabel:SetWordWrap(false)

	local barState = { ratio = 0, indeterminate = false, pulse = 0 }
	local function RenderBarFill()
		if barState.indeterminate then
			local segW = math.max(16, TRACK_W * 0.28)
			local travel = math.max(0, TRACK_W - segW)
			local offset = travel * barState.pulse
			barFill:ClearAllPoints()
			barFill:SetPoint("TOPLEFT", barTrack, "TOPLEFT", offset, 0)
			barFill:SetPoint("BOTTOMLEFT", barTrack, "BOTTOMLEFT", offset, 0)
			barFill:SetWidth(segW)
			barFill:Show()
		elseif barState.ratio <= 0.001 then
			barFill:Hide()
		else
			local ratio = math.max(0, math.min(1, barState.ratio))
			barFill:ClearAllPoints()
			barFill:SetPoint("TOPLEFT", barTrack, "TOPLEFT", 0, 0)
			barFill:SetPoint("BOTTOMLEFT", barTrack, "BOTTOMLEFT", 0, 0)
			barFill:SetWidth(math.max(1, TRACK_W * ratio))
			barFill:Show()
		end
	end
	local function StopBarUpdate()
		ahLoadingBar:SetScript("OnUpdate", nil)
	end
	function ahLoadingBar:SetIndeterminate(enabled)
		barState.indeterminate = enabled == true
		if barState.indeterminate then
			barState.pulse = 0
			ahLoadingBar:SetScript("OnUpdate", function(_, elapsed)
				if not barState.indeterminate then
					return
				end
				barState.pulse = (barState.pulse + (tonumber(elapsed) or 0) * 1.15) % 1
				RenderBarFill()
			end)
		else
			StopBarUpdate()
			RenderBarFill()
		end
	end
	function ahLoadingBar:SetValue(current, max)
		barState.indeterminate = false
		StopBarUpdate()
		local ratio
		if type(max) == "number" and max > 0 then
			ratio = (tonumber(current) or 0) / max
		else
			ratio = tonumber(current) or 0
		end
		barState.ratio = math.max(0, math.min(1, ratio))
		RenderBarFill()
	end
	function ahLoadingBar:SetLabelFitted(text, maxWidth)
		local shown, full = Theme.FitText(barLabel, text, maxWidth)
		ahLoadingBar._shownText = shown
		return shown, full
	end
	-- The "SYNC" word before the label, on its own frame so that it alone blinks. `level` is nil (hidden), "good", "warn" or "bad":
	-- green stays still, yellow and red blink.
	local syncTag = CreateFrame("Frame", nil, ahLoadingBar)
	syncTag:SetPoint("LEFT", barTrack, "RIGHT", TRACK_LABEL_GAP, 0)
	syncTag:SetSize(1, 14)
	local syncText = Theme.CreateText(syncTag, "body", "good")
	syncText:SetPoint("LEFT", syncTag, "LEFT", 0, 0)
	syncTag:Hide()
	local syncLevel = nil
	local SYNC_GAP = 6
	---@param level string|nil
	---@return number width  the room the word takes from the label
	function ahLoadingBar:SetSyncLevel(level)
		local width = 0
		if level then
			syncText:SetText(Agio.Strings.T("ah", "menu_tag_sync"))
			local color = Theme.Token(level)
			syncText:SetTextColor(color[1], color[2], color[3], 1)
			width = (Theme.MeasureText(syncText, 34) or 34) + SYNC_GAP
			syncTag:SetWidth(width)
		end
		barLabel:SetPoint("LEFT", barTrack, "RIGHT", TRACK_LABEL_GAP + width, 0)
		if level ~= syncLevel then
			syncLevel = level
			Agio.Motion.Stop(syncTag)
			syncTag:SetShown(level ~= nil)
			syncTag:SetAlpha(1)
			if level == "warn" or level == "bad" then
				Agio.Motion.Pulse(syncTag, 0.25, 1, 1.2)
			end
		end
		ahLoadingBar._syncLevel = level
		return width
	end
	function ahLoadingBar:Reset()
		barState.indeterminate = false
		barState.ratio = 0
		StopBarUpdate()
		RenderBarFill()
	end

	f._loadingBar = ahLoadingBar -- the test hook of the bar (tests/full_scan_window.lua)
	f._fullScanBtn = fullScanBtn -- the test hook of the Full Scan button (tests/full_scan_window.lua)
	-- The zones of the guided tour (Agio.Tour, UI/Tours/*.lua), read only: the footer's Full Scan and its status (shown in every
	-- section, hidden in browse mode), the browse source line, the lists window's minimise button (or its strip when
	-- minimised; a function: the window is built on its first show) and the views' own parts. A tour lights a zone and never
	-- changes it.
	f.tourParts = {
		fullScan = fullScanBtn,
		status = ahLoadingBar,
		source = function() return sourceLine end,
		lists = function()
			local quick = Agio.UI and Agio.UI.QuickBuyList
			if quick and type(quick.TourListsZone) == "function" then
				return quick.TourListsZone()
			end
			return nil
		end,
		buy = buyView.tourParts,
		side = sideChart.tourParts,
	}
	-- The guided tour of the browse mode is its own (section "buy_browse"); the normal mode uses the section "buy".
	f.tourSection = function()
		return InBrowse() and "buy_browse" or nil
	end
	-- The test hook of the QA tester: the view of a tab ("buy", "sell", "sniper"), nil while that tab is not built yet.
	f._viewOf = function(key)
		if key == "buy" then return buyView end
		if key == "sell" then return sellView end
		if key == "sniper" then return sniperView end
		return nil
	end

	-- Loads an item in the Buy tab, for the quick buy list's row click: the tab is switched to Buy when it is not the one on
	-- screen, then the Buy view selects the item as its own item list does (SelectItemById, so its offers are searched).
	-- False when this window is not on screen.
	---@param itemID number
	---@return boolean loaded
	AHFrame.ShowBuyItem = function(itemID, source)
		if not f:IsShown() then
			return false
		end
		if activeTab ~= "buy" then
			SelectTab("buy")
		end
		return buyView:SelectItemById(itemID, source)
	end

	-- Runs a text search in the Buy tab (the generic auction API). False when the window is not on screen.
	---@param text string
	---@return boolean searched
	AHFrame.SearchText = function(text)
		if not f:IsShown() then
			return false
		end
		if activeTab ~= "buy" then
			SelectTab("buy")
		end
		if buyView and type(buyView.SearchText) == "function" then
			return buyView:SearchText(text) == true
		end
		return false
	end

	-- The item id selected in the Buy tab (nil when none), for the quick buy list's synchronized row highlight.
	---@return number|nil
	AHFrame.GetBuyItemId = function()
		if buyView and type(buyView.GetSelectedItemId) == "function" then
			return buyView:GetSelectedItemId()
		end
		return nil
	end

	local searchLoadingText = nil -- the text of the search that is loading, nil when none
	local searchLoadingProgress = nil -- { current, max } when the loading shows a count (the price refresh), else nil
	local scanView = nil -- the bar view of a running Full Scan (FullScanStatus.BarView), nil while the scan is idle

	local barSync = nil -- the colour of the SYNC word, nil while the bar shows something else
	local barText = nil -- the label the bar shows (the scan, the search or the last scan)
	-- The label of the progress slot when nothing is loading: the last Full Scan's age (prototype "Último escaneo: ...").
	local function LastScanLabel()
		local houseKey = Agio.AH and Agio.AH.PlayerHouseKey and Agio.AH.PlayerHouseKey()
		local scanAt = houseKey and Agio.HouseLatest and Agio.HouseLatest.GetFullScanAt
			and Agio.HouseLatest.GetFullScanAt(houseKey) or nil
		local age = nil
		if scanAt then
			local FormatAge = Agio.UI.SideChartPanel and Agio.UI.SideChartPanel.FormatAge
			local now = _G.time and _G.time() or 0
			if FormatAge then
				age = FormatAge({ ageSec = math.max(0, now - scanAt) })
			end
		end
		return Agio.Strings.T("ah", "footer_last_scan", age or Agio.Strings.T("ah", "browse_scan_never"))
	end

	-- The seconds since the Agio Sync prices of the open house (the player's own while browsing) were read, nil without them. A
	-- price names only its hour, so the prices of the hour of the last sync are as old as that sync.
	local function SyncPriceSeconds()
		local sync = Agio.Sync and Agio.Sync.State() or nil
		if not sync or not sync.present then
			return nil
		end
		local at, dayOnly = Agio.PriceEngine.GetHousePricesAt(Agio.AH.GetOpenHouseKey() or Agio.AH.PlayerHouseKey())
		if not at then
			return nil
		end
		if sync.lastSyncAt then
			at = math.min(sync.lastSyncAt, at + (dayOnly and 86400 or 3600))
		end
		return math.max(0, (_G.time and _G.time() or 0) - at), sync.running
	end

	-- What the bar says at rest: with the Agio Sync app running, the age of its prices and the colour of the SYNC word (green
	-- under 30 minutes, yellow up to 40, red after that); else the last Full Scan's age.
	local SYNC_FRESH_SEC, SYNC_LATE_SEC = 30 * 60, 40 * 60
	---@return string text
	---@return string|nil level
	local function RestLabel()
		local sec, running = SyncPriceSeconds()
		local age = sec and running and Agio.UI.SideChartPanel.FormatAge({ ageSec = sec }) or nil
		if not age then
			return LastScanLabel(), nil
		end
		return age, sec < SYNC_FRESH_SEC and "good" or (sec <= SYNC_LATE_SEC and "warn" or "bad")
	end

	local function LayoutLoadingBar()
		if InBrowse() then
			ahLoadingBar:Hide()
			return
		end
		local taken = ahLoadingBar:SetSyncLevel(barSync)
		ahLoadingBar:SetLabelFitted(barText or "", LABEL_W - taken)
		ahLoadingBar:Show()
	end

	-- Shows what the bar is for now: the Full Scan while it runs (it takes precedence), else the search loading, else the
	-- last scan's age, with an empty track (prototype .ah-prog).
	local function RenderBar()
		barSync = nil
		if scanView then
			barText = scanView.label
			if not scanView.indeterminate then
				ahLoadingBar:SetIndeterminate(false)
				ahLoadingBar:SetValue(scanView.progress, scanView.total)
			else
				ahLoadingBar:SetIndeterminate(true)
			end
		elseif searchLoadingText then
			barText = searchLoadingText
			if searchLoadingProgress then
				ahLoadingBar:SetIndeterminate(false)
				ahLoadingBar:SetValue(searchLoadingProgress.current, searchLoadingProgress.max)
			else
				ahLoadingBar:SetIndeterminate(true)
			end
		else
			barText, barSync = RestLabel()
			ahLoadingBar:SetIndeterminate(false)
			ahLoadingBar:SetValue(0, 1)
		end
		LayoutLoadingBar()
	end

	-- The age at rest moves on while the window is open: one look every 30 seconds, none while it is shut.
	local REST_TICK_SEC = 30
	local restTick = 0
	ahLoadingBar:HookScript("OnShow", function()
		restTick = restTick + 1
		local token = restTick
		local timer = _G.C_Timer
		if not (timer and type(timer.After) == "function") then
			return
		end
		local function Tick()
			if token ~= restTick or not ahLoadingBar:IsVisible() then
				return
			end
			if not scanView and not searchLoadingText then
				RenderBar()
			end
			timer.After(REST_TICK_SEC, Tick)
		end
		timer.After(REST_TICK_SEC, Tick)
	end)

	-- The bar follows the window: its room changes with the strip's width, and its label is re-cut with the text scale.
	bottom:HookScript("OnSizeChanged", LayoutLoadingBar)
	Theme.OnFontsChanged(LayoutLoadingBar)
	f._updateGold = function()
		UpdateGold()
	end

	-- `current` and `max` (optional, both numbers) draw the bar filled to current/max with the text; without them it pulses.
	local function SetAHLoading(active, text, current, max)
		searchLoadingText = active and (text or Agio.Strings.T("ah", "ah_loading")) or nil
		searchLoadingProgress = (active and type(current) == "number" and type(max) == "number" and max > 0)
			and { current = current, max = max } or nil
		RenderBar()
	end
	f._setLoading = SetAHLoading
	AHFrame.SetLoading = SetAHLoading

	-- The Full Scan button: disabled (greyed out, not clickable) while a scan runs and during its cooldown. Its label is always
	-- "Full Scan"; its tooltip says why it cannot scan now and, during a wait, the minutes left (FullScanStatus.TooltipText).
	local FULL_SCAN_REST_ALPHA = 1
	local FULL_SCAN_DISABLED_ALPHA = 0.45
	local fullScanLocked = false
	local fullScanRunning = false
	local fullScanStatus = nil
	local fullScanHovered = false
	-- The tooltip text for the status now: the refusal of the scanner is asked only when no scan runs and no wait is left.
	local function FullScanTipText(status)
		local block = nil
		local waiting = (type(status) == "table" and (status.remainingCooldown or 0) > 0) or false
		if not FullScanStatus.IsRunning(status) and not waiting and Agio.AuctionScanner and Agio.AuctionScanner.CanFullScan then
			local ok, reason = Agio.AuctionScanner.CanFullScan()
			if not ok then
				block = reason
			end
		end
		return FullScanStatus.TooltipText(status, block, LastScanLabel())
	end
	-- The cooldown and the offer of Continue end without an event, so while the window is shown and one of them lasts, it re-reads
	-- the status every second (a sync supersedes the tick it armed before; a hidden window arms none, and OnShow syncs again).
	local cooldownTick = 0
	local function SyncFullScanButton(st)
		local status = st or (Agio.AuctionScanner and Agio.AuctionScanner.GetFullScanStatus and Agio.AuctionScanner.GetFullScanStatus())
		local locked = FullScanStatus.ButtonLocked(status)
		local running = FullScanStatus.IsRunning(status)
		fullScanLocked = locked
		fullScanRunning = running
		fullScanStatus = status
		if Agio.Motion and type(Agio.Motion.SetPulse) == "function" then
			Agio.Motion.SetPulse(fullScanBtn, running)
		end
		Theme.FitText(fullScanBtn._label, FullScanStatus.ButtonLabel(status), FULL_SCAN_W - 12)
		-- An open tooltip follows the wait: the minutes left change each second, and it changes when the wait ends.
		if fullScanHovered then
			Theme.Tooltip.Show(fullScanBtn, FullScanTipText(status))
		end
		if locked then
			if not fullScanBtn.IsEnabled or fullScanBtn:IsEnabled() then
				fullScanBtn:Disable()
			end
		else
			if not fullScanBtn.IsEnabled or not fullScanBtn:IsEnabled() then
				fullScanBtn:Enable()
			end
		end
		-- While a scan runs the button stays fully readable (the pulse is the activity signal); only the cooldown dims it.
		-- Prototype .bt[disabled] is 45 % opaque; an idle button is fully opaque.
		fullScanBtn:SetAlpha(running and 1.0 or (locked and FULL_SCAN_DISABLED_ALPHA or FULL_SCAN_REST_ALPHA))
		scanView = FullScanStatus.BarView(status)
		RenderBar()
		cooldownTick = cooldownTick + 1
		local timer = _G.C_Timer
		local mayChange = status and ((status.remainingCooldown or 0) > 0 or status.otherAddon == true or status.offerPageScan == true)
		if mayChange and f:IsShown() and timer and timer.After then
			local mine = cooldownTick
			timer.After(1, function()
				if mine == cooldownTick and f:IsShown() then
					SyncFullScanButton()
				end
			end)
		end
	end

	fullScanBtn:HookScript("OnEnter", function(self)
		fullScanHovered = true
		if not fullScanLocked then
			self:SetAlpha(1.0)
		else
			-- A disabled button takes no hover look: the base hover is dropped again, the tooltip is what shows.
			self._hover = false
			self:Restyle()
		end
		Theme.Tooltip.Show(self, FullScanTipText(fullScanStatus))
	end)
	fullScanBtn:HookScript("OnLeave", function(self)
		fullScanHovered = false
		self:SetAlpha(fullScanRunning and 1.0 or (fullScanLocked and FULL_SCAN_DISABLED_ALPHA or FULL_SCAN_REST_ALPHA))
		Theme.Tooltip.Hide()
	end)
	-- A refused press, of Full Scan or of Continue, shows one toast with its reason.
	local function NotifyScanRefusal(reason)
		if reason == Agio.Enums.PurchaseRefusal.AH_CLOSED then
			Agio.Kit.Notify(FullScanText("start_ah_closed"), "warn")
		elseif reason == Agio.Enums.PurchaseRefusal.BUSY then
			Agio.Kit.Notify(FullScanText("start_busy"), "warn")
		elseif reason == Agio.Enums.PurchaseRefusal.THROTTLED then
			Agio.Kit.Notify(FullScanText("start_throttled"), "warn")
		elseif reason == "running" then
			Agio.Kit.Notify(FullScanText("start_running"), "info")
		elseif reason == "limited_account" then
			Agio.Kit.Notify(FullScanText("start_limited_account"), "warn")
		elseif reason == "unsupported" then
			Agio.Kit.Notify(FullScanText("start_unsupported"), "error")
		elseif type(reason) == "number" and reason > 0 then
			Agio.Kit.Notify(FullScanText("start_cooldown", math.ceil(reason / 60)), "info")
		end
		-- A start refused by the client (replicate_failed) is announced by FULL_SCAN_FINISHED, not here.
	end
	fullScanBtn:SetScript("OnClick", function()
		if not Agio.AuctionScanner or not Agio.AuctionScanner.StartFullScan then
			Agio.Log("error", "ah", "fullscan.press.refused", "Full Scan press refused: the scanner is missing", { reason = "no_scanner" })
			Agio.Kit.Notify(FullScanText("start_no_scanner"), "error")
			return
		end
		local liveStatus = (Agio.AuctionScanner.GetFullScanStatus and Agio.AuctionScanner.GetFullScanStatus()) or fullScanStatus
		-- Stop works even while the Sniper is running (B1).
		if liveStatus and (liveStatus.pageScan == "running" or liveStatus.pageScan == "paused") then
			if Agio.AuctionScanner.StopPageScan then
				Agio.AuctionScanner.StopPageScan()
			end
			SyncFullScanButton()
			return
		end
		local sniper = Agio.MODULES and Agio.MODULES.SniperEngine
		if sniper and sniper.IsActive and sniper.IsActive() then
			Agio.Log("info", "ah", "fullscan.press.refused", "Full Scan press refused: the Sniper is active", { reason = "sniper" })
			Agio.Kit.Notify(FullScanText("start_sniper"), "warn")
			return
		end
		-- Continue reads by pages. While it is not offered, the press below asks for the full list.
		if liveStatus and liveStatus.offerPageScan == true then
			local started, pageReason = Agio.AuctionScanner.StartPageScan()
			if not started then
				NotifyScanRefusal(pageReason)
			end
			SyncFullScanButton()
			return
		end
		-- Every refusal of the scanner is logged there (fullscan.blocked, with the busy, throttle and Sniper state).
		local ok, reason = Agio.AuctionScanner.StartFullScan()
		if not ok then
			NotifyScanRefusal(reason)
		else
			Agio.Kit.Notify(FullScanText("start_started"), "info")
		end
		SyncFullScanButton()
	end)

	if Agio.Events and Agio.Events.On then
		-- The Full Scan button and bar follow the status published by Agio.AH.Refresh (it republishes every Full Scan change).
		Agio.Events.On("AH_REFRESH_STATE", function(status)
			SyncFullScanButton(status and status.scan)
		end)
		Agio.Events.On("AH_LOADING_STATE", function(active, text, current, max)
			SetAHLoading(active == true, text, current, max)
		end)
	end
	SyncFullScanButton()

	-- The 'R' refresh runs at once: the window performs the refresh of its active tab, and the gate parks a request the client
	-- is not ready for (sent on readiness). While the list on screen is out of date the button blinks in the skin's red
	-- (AH_LIST_STALE until AH_LIST_FRESH); a skin change re-reads the colour.
	local Refresh = Agio.AH.Refresh
	local RefreshSource = Agio.Enums.RefreshSource

	Refresh.Bind({
		perform = function()
			if activeTab == "buy" then
				buyView:QuickRefresh()
			elseif activeTab == "sell" then
				if sellView then sellView:QuickRefresh() end
			elseif activeTab == "sniper" then
				if sniperView then sniperView:QuickRefresh() end
			else
				if auctionsView then auctionsView:QuickRefresh() end
			end
		end,
		-- R stops the purchases waiting for the player (Goblin Confirmar, Ask Mode modal, Sniper lot) before it refreshes.
		stopBuys = function(reason)
			return Purchase.StopAll(reason)
		end,
	})

	if Agio.Events and Agio.Events.On then
		Agio.Events.On("AH_LIST_STALE", function(reason)
			listStaleOn = true
			staleTab = activeTab
			Agio.AH.Buy.SetStaleTab(activeTab)
			ShowStaleLook(reason)
		end)
		Agio.Events.On("AH_LIST_FRESH", function(reason)
			listStaleOn = false
			staleTab = nil
			if buyView then
				buyView:SetOffersStale(false)
			end
			Agio.Log("info", "ah", "list.blink.stop", "The offers refresh button stops blinking: the list is current again",
				{ reason = reason })
		end)
	end

	f:EnableKeyboard(true)
	if f.SetPropagateKeyboardInput then
		f:SetPropagateKeyboardInput(true)
	end
	f:SetScript("OnKeyDown", function(self, key)
		local inCombat = _G.InCombatLockdown and _G.InCombatLockdown()
		local focused = _G.GetCurrentKeyBoardFocus and _G.GetCurrentKeyBoardFocus()
		local hasMod = _G.IsModifierKeyDown and _G.IsModifierKeyDown()
		if inCombat or focused ~= nil or hasMod or InBrowse() or not Agio.Config.Get("ahRefreshHotkey") then
			if self.SetPropagateKeyboardInput then self:SetPropagateKeyboardInput(true) end
			return
		end
		if key == "R" then
			if self.SetPropagateKeyboardInput then self:SetPropagateKeyboardInput(false) end
			Refresh.RequestRefresh(RefreshSource.HOTKEY)
			return
		end
		if self.SetPropagateKeyboardInput then self:SetPropagateKeyboardInput(true) end
	end)

	if Agio.Events and Agio.Events.On then
		Agio.Events.On("PROFESSION_REAGENTS_SEARCH", function(payload)
			Agio.SafeCall("ah", "reagent_search.forward", function()
				if not (mainFrame and mainFrame:IsShown()) or InBrowse() then
					Agio.Log("info", "ah", "reagent_search.deferred", "Reagent search received with the AH closed")
					Agio.Kit.Notify(Agio.Strings.T("ah", "ah_reagent_open_ah"), "info")
					return
				end
				-- The search runs inside the Buy view, so that tab must be visible first;
				-- a hidden view ignores its own result events.
				if activeTab ~= "buy" then
					SelectTab("buy")
				end
				if buyView then
					buyView:SearchReagents(payload)
				end
			end)
		end)
	end

	f:HookScript("OnShow", function()
		-- The window opens with the size and place of its mode, whatever the layout it was last laid out for.
		SyncLayout()
		f._updateGold()
		SyncFullScanButton()
		Agio.OpenTiming.Mark("window.layout")
		SelectTab(activeTab)
		Agio.OpenTiming.Mark("window.tab")
	end)
	f:HookScript("OnHide", function()
		-- A window hidden under the pointer takes the Full Scan tooltip with it.
		if fullScanHovered then
			fullScanHovered = false
			Theme.Tooltip.Hide()
		end
		-- The window closed: the landing mark of "Mis Subastas" ends (a reopened window does not blink for an old posting).
		ClearSaleMark()
		-- Read first: the end of a browse session clears the flag below. A browse session opened no auction house, so the
		-- Blizzard frame and the client's close are not touched when it ends.
		local wasBrowse = InBrowse()
		-- The buy lists window closes with its Auction House window, browse included.
		if Agio.UI.QuickBuyList then
			Agio.UI.QuickBuyList.CloseWithWindow()
		end
		Coordinator.Reset()
		-- The Ask Mode confirmation is its own frame: it must not outlive the window it confirms for.
		Coordinator.CloseAskModal("ah_closed")
		SetAHLoading(false)
		if buyView and buyView.CancelReagentSearch then
			buyView:CancelReagentSearch()
		end
		-- The item list order of Buy is session-only: the window opens again in the default order.
		if buyView then
			buyView:ResetItemSort()
		end
		if wasBrowse then
			Agio.AH.SetBrowse(false)
			Agio.MODULES.BrowseIndex.CancelBrowseWork("window_closed")
			local sessionMs = browseOpenedAt and math.floor(NowMs() - browseOpenedAt + 0.5) or nil
			browseOpenedAt = nil
			Agio.Log("info", "ah", "browse.close", "Browse window closed", nil, sessionMs)
			-- The normal controls come back now, so the next opening (the auction house or a new browse) starts from them.
			AHFrame.ApplyMode()
		end
		if not userSwitchedToBlizz and not wasBrowse then
			Agio.AH.Api.RestoreBlizzardFrame()
			Agio.AH.Api.CloseAuctionHouse()
		end
	end)

	-- A live theme change never closes the window: it is laid out again at once when shown, or when it next opens
	-- (Theme.Windows.Opened): the bar takes the new metrics, the tabs are laid out again, and the Full Scan button, its offset and the loading bar follow the
	-- row (the tabs in the footer push them right).
	-- The data-source line of browse mode (the text is set by RefreshSourceLine). It is shown only while it fits in the title band
	-- between the title and the close button: at a large text scale it is hidden rather than drawn over them.
	local sourceText = ""
	-- The title keeps the room of the status text (f.titleReserve); the shell centres the title in what is left.
	local function SetTitleReserve(px)
		if (f.titleReserve or 0) == px then
			return
		end
		f.titleReserve = px
		f:RelayoutShell()
	end
	local function LayoutSourceLine()
		if not InBrowse() or sourceText == "" or not sourceLine then
			if sourceLine then sourceLine:Hide() end
			SetTitleReserve(0)
			return
		end
		-- A status text wider than the bar is hidden rather than drawn over the title.
		local width = Theme.MeasureText(sourceLine, 0) or 0
		if width > top:GetWidth() * 0.6 then
			sourceLine:Hide()
			SetTitleReserve(0)
			return
		end
		sourceLine:Show()
		SetTitleReserve(width + TITLE_SOURCE_GAP)
	end
	Theme.OnFontsChanged(LayoutSourceLine)

	-- The age of the Agio Sync prices (whole days) and of the player's own last Full Scan, as the browse line says them.
	local function RefreshSourceLine()
		if not InBrowse() then
			sourceText = ""
			LayoutSourceLine()
			return
		end
		local FormatAge = Agio.UI.SideChartPanel.FormatAge
		local syncSec = SyncPriceSeconds()
		local syncAge = syncSec and FormatAge({ ageSec = syncSec }) or FormatAge({ ageDays = Agio.PriceEngine.ProviderAgeDays() })
			or Agio.Strings.T("ah", "browse_age_unknown")
		local houseKey = Agio.AH.PlayerHouseKey()
		local scanAt = houseKey and Agio.HouseLatest.GetFullScanAt(houseKey) or nil
		local now = _G.time and _G.time() or 0
		local scanAge = scanAt and FormatAge({ ageSec = math.max(0, now - scanAt) }) or nil
		sourceText = Agio.Strings.T("ah", "browse_source_scan", scanAge or Agio.Strings.T("ah", "browse_scan_never"))
		if Agio.Sync and Agio.Sync.IsPresent() then
			sourceText = Agio.Strings.T("ah", "browse_source_sync", syncAge) .. "    " .. sourceText
		end
		if sourceLine then
			sourceLine:SetText(sourceText)
		end
		LayoutSourceLine()
	end

	-- The controls of the window for its mode. Browse mode (Ver subasta): no auction house is open, so the header's WoW UI and R
	-- buttons, the Full Scan and the Sell, Sniper and My auctions tabs are hidden, the Buy tab reads "Prices", and the Buy view
	-- hides the controls that act on the auction house (BuyView.ApplyBrowseMode). OnShow runs only when the window is shown,
	-- so an open window is laid out here as well (an auction house opened while browsing).
	local Relayout
	local function ApplyMode()
		local browse = InBrowse()
		-- The size and place follow the mode before the columns are laid out below (they are sized from the width). A call
		-- without a mode change moves nothing: UseLayout does nothing when the window has the mode's layout already.
		SyncLayout()
		-- The side bar and the rail belong to the open auction house: the body takes their room while browsing.
		Relayout()
		nativeBtn:SetShown(not browse)
		if f.UpdateHelpButton then
			f:UpdateHelpButton()
		end
		fullScanBtn:SetShown(not browse)
		for _, key in ipairs({ "buy", "sell", "sniper", "auctions" }) do
			-- Browse mode has no tab row at all (one section, as the prototype); otherwise the tabs show unless the side bar does.
			local show = not navActive and not browse
			tabButtons[key]:SetShown(show)
		end
		tabButtons.buy._label:SetText(Agio.Strings.T("ah", browse and "ah_tab_prices" or "ah_tab_buy"))
		if navActive and navBar then
			navBar:SetMode(Theme.Navigation())
			navBar:SetActive(activeTab)
			SyncNavVisibility()
		end
		SyncSaleMark()
		-- The price panel and the columns follow the mode first: the lists drawn next read their widths.
		Agio.OpenTiming.Mark("mode.layout")
		sideChart:SetBrowseLayout(browse)
		Agio.OpenTiming.Mark("mode.side")
		ApplyColumnLayout()
		ApplySplitterVisibility()
		buyView:ApplyBrowseMode(browse)
		if Agio.UI.QuickBuyList and Agio.UI.QuickBuyList.ApplyBrowseMode then
			Agio.UI.QuickBuyList.ApplyBrowseMode()
		end
		RefreshSourceLine()
		Agio.OpenTiming.Mark("mode.rest")
		RenderBar()
		if f.RelayoutShell then
			f:RelayoutShell()
		end
		Theme.Text.OnContainerShown(f)
		if Agio.Tour and Agio.Tour.NotifySection then
			Agio.Tour.NotifySection(f)
		end
	end
	AHFrame.ApplyMode = ApplyMode
	-- Draws the active tab again (the lists of the mode just changed).
	AHFrame.RefreshTab = function()
		SelectTab(activeTab)
	end
	f._browseHooks = {
		native = nativeBtn,
		fullScan = fullScanBtn,
		tabs = tabButtons,
		sourceLine = sourceLine,
		sideChart = sideChart,
		body = body,
		vSplit1 = vSplit1,
		vSplit2 = vSplit2,
	}

	Relayout = function()
		PAD = Theme.Num("pad") or 18
		COL_GAP = Theme.Num("gap") or 14
		COL_TOP = Theme.Heading.Metrics().height
		PlaceAsides()
		local row = RowForActive()
		if row ~= tabRow then
			for _, b in pairs(tabButtons) do
				b:SetParent(row)
			end
			tabRow = row
		end
		local mode = Theme.Navigation()
		local browse = InBrowse()
		-- Browse mode (Ver subasta) has one section, as the prototype (AG.defs.ah.sections = [buy]): no side bar, no rail
		-- and no tab row, so the content starts at the window's pad.
		local usingNav = false
		if browse then
			if navBar then navBar:Hide() end
			navActive = false
		else
			usingNav = SyncNav(mode)
		end
		local bottomInset = Agio.Theme.Tabs.Layout(f, tabRow, bottom, FOOTER_BAND_H)
		if usingNav then
			local navW = mode == "side" and 196 or 72
			body:ClearAllPoints()
			body:SetPoint("TOPLEFT", f, "TOPLEFT", navW + PAD, -Agio.Theme.TitleBar.Bottom())
			body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, bottomInset + PAD)
			for _, b in pairs(tabButtons) do
				b:Hide()
			end
		else
			body:ClearAllPoints()
			body:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -Agio.Theme.TitleBar.Bottom())
			body:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -PAD, bottomInset + PAD)
			for _, b in pairs(tabButtons) do
				b:SetShown(not browse)
			end
		end
		-- The right-hand group stays at its prototype slot whatever the navigation mode or the tab widths.
		fullScanBtn:ClearAllPoints()
		fullScanBtn:SetPoint("RIGHT", bottom, "RIGHT", -(GOLD_INSET + GOLD_SLOT_W + 10 + BAR_SLOT_W + 10), 0)
		LayoutLoadingBar()
	end
	Agio.Theme.Windows.Register("ah", { frame = f, close = function() f:Hide() end, relayout = Relayout })

	f:Hide()
	mainFrame = f
	Agio.Log("info", "ah", "ahframe.build", "AH shell + BuyView built", nil, math.floor((NowMs() - buildStartMs) + 0.5))
	return f
end

--- The item id of a stored item key ("i:<id>" or a number), nil when it has none.
local function ItemIdOf(key)
	local id = (Agio.ItemKey and Agio.ItemKey.ToID and Agio.ItemKey.ToID(key)) or tonumber(tostring(key):match("(%d+)"))
	if id and id > 0 then return id end
	return nil
end

-- The Top sellers ranking is built when the Auction House opens (it is not kept between sessions). Its first rows then get
-- their item data, spread over time.
---@param list table[]
local function RequestTopSellerRows(list)
	local ids = {}
	for i = 1, math.min(#list, Agio.MODULES.TopSellers.ROWS) do
		local id = ItemIdOf(list[i].key)
		if id then ids[#ids + 1] = id end
	end
	Agio.ItemInfo.RequestSpread(ids)
end

-- Test hook: builds the window now (the game builds it on the first AUCTION_HOUSE_SHOW).
AHFrame.BuildForTests = BuildFrame

-- Back to Agio: the icon on the game's own Auction House window (Agio.NativeReturn, docs/spec/03). A click parks that
-- window again and shows Agio's window; the house session stays open (no close, no query).
-- Shows Agio's house window. It is the one function that the opening of the Auction House (AUCTION_HOUSE_SHOW) and the
-- return icon (the click of "Volver a Agio") both use: Blizzard's window is parked (the house session stays open: no close,
-- no query), Agio's window is shown (its OnShow lays out the tabs again) and the buy lists window opens beside it in the
-- state it had (minimised or open, the saved layout). The lists open after Agio's window: with no house window on screen
-- they would ask for browse mode. `timing` (optional) marks the steps of the opening.
local function ShowHouseWindow(timing)
	local f = mainFrame
	if not f then
		return false
	end
	Agio.AH.Api.HideBlizzardFrame()
	if timing then
		timing.Mark("native")
	end
	f:Show()
	if timing then
		timing.Mark("window")
	end
	if Agio.UI.QuickBuyList then
		Agio.UI.QuickBuyList.Show()
	end
	if timing then
		timing.Mark("lists")
	end
	return true
end

-- The click of "Volver a Agio" on the game's Auction House window: Agio's window comes back, the house stays open.
local function ReturnToAgio()
	userSwitchedToBlizz = false
	ShowHouseWindow(nil)
	Agio.Log("info", "ah", "frame.native.return", "Back to Agio: Agio's window and its buy lists shown again, the house stays open")
end
AHFrame.ReturnToAgio = ReturnToAgio

local function AttachReturnIcon()
	if not Agio.NativeReturn then
		return
	end
	Agio.SafeCall("ah", "blizzard.return", function()
		Agio.NativeReturn.Attach({
			key = "ah",
			window = _G.AuctionHouseFrame,
			tooltip = function() return Agio.Strings.T("ah", "ah_return_tip") end,
			isOn = function() return Agio.Modules.Enabled("Agio_AH") end,
			isParked = function() return Agio.NativePanels.IsParked(_G.AuctionHouseFrame) end,
			onClick = ReturnToAgio,
		})
	end)
end

local StartDataPrewarm

if Agio.Events and Agio.Events.RegisterWoWEvent then
	-- Same behaviour as the game: when the player walks away from the auctioneer the client
	-- closes AuctionHouseFrame. It is only alpha-hidden by us, so hooking its OnHide mirrors
	-- that close on our window, exactly like Blizzard's own frame.
	local function HookBlizzardAHClose()
		local blizz = _G.AuctionHouseFrame
		---@cast blizz AHBlizzardFrame
		if not blizz or blizz._twCloseHooked or type(blizz.HookScript) ~= "function" then
			return
		end
		blizz._twCloseHooked = true
		blizz:HookScript("OnHide", function()
			-- A browse window opens no auction house: the client's close of one does not end it.
			if InBrowse() then
				return
			end
			if _G.InCombatLockdown and _G.InCombatLockdown() then
				return
			end
			Agio.Log("info", "ah", "frame.native.close", "Auction house closed by the client (walked away)")
			userSwitchedToBlizz = false
			Agio.AH.Api.RestoreBlizzardFrame()
			if mainFrame and mainFrame:IsShown() then
				mainFrame:Hide()
			end
		end)
	end

	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_SHOW", function()
		local showStartMs = NowMs()
		local wasFirstBuild = (mainFrame == nil)
		local Timing = Agio.OpenTiming
		Timing.Mark("others")
		userSwitchedToBlizz = false
		local f = BuildFrame()
		if not f then
			Timing.Finish()
			return
		end
		Timing.Mark("build")
		-- An auction house opened while the window browses: the window switches to the normal mode. The controls are drawn
		-- again first, as the window's OnShow does not run again while it is shown.
		if Agio.AH.SetBrowse(false) then
			Agio.MODULES.BrowseIndex.CancelBrowseWork("auction_house_opened")
			Agio.Log("info", "ah", "browse.mode", "Auction house opened while browsing: the window switches to the normal mode",
				{ from = "browse", to = "normal" })
			AHFrame.ApplyMode()
			if f:IsShown() then
				AHFrame.RefreshTab()
			end
			Timing.Mark("switch")
		end
		Agio.SafeCall("ah", "blizzard.hook", HookBlizzardAHClose)
		AttachReturnIcon()
		-- The window and its buy lists open through the one function the return icon also uses (ShowHouseWindow); the
		-- buy lists window opens with the Auction House, docked beside it, on every opening.
		ShowHouseWindow(Timing)
		-- The data (price history, browse index and top sellers) is prepared on the first opening in small steps per frame,
		-- out of combat (Agio.Prewarm.Run); later openings only ensure the open house's ranking and any cancelled browse index.
		local openHouse = Agio.AH and type(Agio.AH.GetOpenHouseKey) == "function" and Agio.AH.GetOpenHouseKey() or nil
		local startedNow = StartDataPrewarm("ah.open", openHouse)
		Timing.Mark("history")
		if not startedNow then
			Agio.SafeCall("ah", "history.ensure", Agio.HistoryStore.Ensure, "ah.open")
			Agio.SafeCall("ah", "passive.start", Agio.AuctionScanner.StartPassiveScan)
			-- The Top sellers ranking of the open house is rebuilt here, in chunks, for the Más vendidos view (cached while
			-- the data is unchanged). At the neutral house it uses the neutral house's own sales data.
			if Agio.PriceEngine and Agio.PriceEngine.WarmTopSellers then
				Agio.PriceEngine.WarmTopSellers(RequestTopSellerRows, openHouse)
			end
			local BI = Agio.MODULES and Agio.MODULES.BrowseIndex
			if BI and type(BI.StartPrewarm) == "function" and not BI.Peek() and _G.C_Timer and type(_G.C_Timer.After) == "function" then
				BI.StartPrewarm(function()
					if Agio.Events and Agio.Events.Emit then
						Agio.Events.Emit("BROWSE_INDEX_CHANGED", 0)
					end
				end)
			end
		end
		Timing.Mark("ranking")
		Timing.Finish()
		Agio.Log("debug", "ah", "ahframe.show", "AH frame shown", { firstBuild = wasFirstBuild }, math.floor((NowMs() - showStartMs) + 0.5))
	end)
	Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_CLOSED", function()
		userSwitchedToBlizz = false
		Agio.AH.Api.RestoreBlizzardFrame()
		if mainFrame and mainFrame:IsShown() then
			mainFrame:Hide()
		end
	end)
	-- Native close: hidden Blizzard frames never receive Show/Hide, so mirror the closing of
	-- Blizzard's own AuctionHouseFrame (what happens when the player walks away). No movement or
	-- distance heuristics: only the native frame lifecycle.
	if _G.AuctionHouseFrame and type(_G.AuctionHouseFrame.HookScript) == "function" then
		_G.AuctionHouseFrame:HookScript("OnHide", function()
			if not (mainFrame and mainFrame:IsShown()) or InBrowse() then
				return
			end
			if _G.InCombatLockdown and _G.InCombatLockdown() then
				return
			end
			Agio.Log("info", "ah", "frame.native.hide", "Auction house closed natively (Blizzard frame hidden)")
			userSwitchedToBlizz = false
			Agio.AH.Api.RestoreBlizzardFrame()
			mainFrame:Hide()
		end)
	end
	-- Native behaviour: Blizzard closes the AH when the server ends the session (walking away,
	-- teleport, logout). That arrives as AUCTION_HOUSE_CLOSED and is handled below; no extra
	-- movement heuristics here on purpose.
	Agio.Events.RegisterWoWEvent("PLAYER_MONEY", function()
		if mainFrame and mainFrame:IsShown() and mainFrame._updateGold then
			mainFrame._updateGold()
		end
	end)
end

-- Post-login prewarm (Agio.Prewarm runs the steps, one per frame, out of combat). Cheap and visible first: the window
-- shell, the item data (icons, names) of the favorites, the three views and QuickBuyList. The heavy data (Agio_History,
-- BrowseIndex and Top sellers) is prepared on the first opening of the Auction House or Browse Auction House so a player
-- who never opens either pays nothing. Live queries of the Auction House are never sent here.
local function PrewarmSteps()
	local steps = {
		{ name = "frame", run = function(done)
			BuildFrame()
			done()
		end },
		{ name = "favorites.items", run = function(done)
			local ids, seen = {}, {}
			local Model = Agio.MODULES and Agio.MODULES.BuyLists
			local fav = Model and Model.FavoriteList and Model.FavoriteList() or nil
			local function Add(container)
				if type(container) ~= "table" or type(container.items) ~= "table" then
					return
				end
				for i = 1, #container.items do
					local rec = container.items[i]
					if type(rec) == "table" and type(rec.id) == "number" and rec.id > 0 and not seen[rec.id] then
						seen[rec.id] = true
						ids[#ids + 1] = rec.id
					end
				end
			end
			if type(fav) == "table" then
				Add(fav)
				for i = 1, #(fav.groups or {}) do
					Add(fav.groups[i])
				end
			end
			Agio.ItemInfo.RequestSpread(ids)
			done()
		end },
	}
	for _, key in ipairs({ "sell", "auctions", "sniper" }) do
		steps[#steps + 1] = { name = "view." .. key, run = function(done)
			local view = ensureViews and ensureViews[key]()
			if view and view.SetShown then view:SetShown(false) end
			done()
		end }
	end
	steps[#steps + 1] = { name = "quickbuylist", run = function(done)
		if Agio.UI.QuickBuyList and type(Agio.UI.QuickBuyList.Prewarm) == "function" then
			Agio.UI.QuickBuyList.Prewarm()
		end
		done()
	end }
	return steps
end

-- First-opening data prewarm (Agio.Prewarm runs the steps, one per frame, out of combat): Agio_History, BrowseIndex and
-- Top sellers. Runs at most once per session when the Auction House or Browse Auction House opens for the first time.
local function DataPrewarmSteps(reason, openHouse)
	local steps = {
		{ name = "history", run = function(done)
			if Agio.HistoryStore and type(Agio.HistoryStore.Ensure) == "function" then
				Agio.SafeCall("ah", "history.ensure", Agio.HistoryStore.Ensure, reason or "ah.open")
			end
			if reason == "ah.open" and Agio.AuctionScanner and type(Agio.AuctionScanner.StartPassiveScan) == "function" then
				local ahOpen = Agio.AH and type(Agio.AH.GetOpenHouse) == "function" and Agio.AH.GetOpenHouse() ~= nil
				if ahOpen then
					Agio.SafeCall("ah", "passive.start", Agio.AuctionScanner.StartPassiveScan)
				end
			end
			done()
		end },
	}
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		steps[#steps + 1] = { name = "browse.index", run = function(done)
			local BI = Agio.MODULES and Agio.MODULES.BrowseIndex
			if BI and type(BI.StartPrewarm) == "function" and not BI.Peek() then
				BI.StartPrewarm(function()
					if BI.Peek() and Agio.Events and Agio.Events.Emit then
						Agio.Events.Emit("BROWSE_INDEX_CHANGED", 0)
					end
					done()
				end)
			else
				done()
			end
		end }
	end
	steps[#steps + 1] = { name = "topsellers", run = function(done)
		if Agio.PriceEngine and Agio.PriceEngine.WarmTopSellers then
			if openHouse ~= nil or not Agio.IsNeutralAH() then
				Agio.PriceEngine.WarmTopSellers(RequestTopSellerRows, openHouse)
			end
		end
		done()
	end }
	return steps
end

local dataPrewarmStarted = false
StartDataPrewarm = function(reason, openHouse)
	if dataPrewarmStarted then return false end
	dataPrewarmStarted = true
	local function Run()
		Agio.Prewarm.Run(DataPrewarmSteps(reason, openHouse))
	end
	if _G.C_Timer and type(_G.C_Timer.After) == "function" then
		_G.C_Timer.After(0, Run)
	else
		Run()
	end
	return true
end

-- The prewarm starts during the loading screen: on PLAYER_LOGIN, or at once when this addon loads after the login
-- (IsLoggedIn). No fixed wait: every step runs on its own frame (Agio.Prewarm.Run) and is never sent in combat.
-- No step waits for PLAYER_ENTERING_WORLD: the window shell, the item requests and the views need no world state
-- (the bag capture reads again on PLAYER_ENTERING_WORLD, and the sell view redraws on that change).
local prewarmStarted = false
local function StartPrewarm()
	if prewarmStarted then return end
	prewarmStarted = true
	Agio.Prewarm.Run(PrewarmSteps())
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	if _G.IsLoggedIn and _G.IsLoggedIn() then
		StartPrewarm()
	else
		Agio.Events.RegisterWoWEvent("PLAYER_LOGIN", StartPrewarm)
	end
end

-- The module's registration (Agio.Modules): its configuration page.
Agio.Modules.Register({
	key = "ah",
	addon = "Agio_AH",
	configPage = { key = "ah", labelKey = "cfg_mod_ah", descKey = "cfg_desc_ah", order = 10 },
})

-- Opens the window in browse mode (Ver subasta, the minimap menu): the same window and navigation with no auction house open,
-- the known prices only: Agio Sync, the desktop-app data and the player's own readings. Refused with a toast while an auction
-- house is open (the window then shows the normal mode already). Returns true when the window is shown in browse mode.
---@return boolean opened
function AHFrame.OpenBrowse()
	local t0 = NowMs()
	if Agio.AH.GetOpenHouse() ~= nil then
		Agio.Log("info", "ah", "browse.refused", "Browse Auction House refused: an auction house is open", { reason = "ah_open" })
		Agio.Kit.Notify(Agio.Strings.T("ah", "browse_refused_ah_open"), "info")
		return false
	end
	-- The opening is measured from here: each step below ends with a mark, and the measure is logged once the frames settle.
	local Timing = Agio.OpenTiming
	Timing.Begin("browse")
	local f = BuildFrame()
	Timing.Mark("build")
	if not f then
		Timing.Finish()
		return false
	end
	-- The index is kept for the session: a new browse session does not read the items again. Only another realm drops it.
	local BrowseIndex = Agio.MODULES.BrowseIndex
	BrowseIndex.EnsureRealm(Agio.AH.PlayerHouseKey())
	local wasShown = f:IsShown()
	Agio.AH.SetBrowse(true)
	browseOpenedAt = NowMs()
	Timing.Mark("prepare")
	AHFrame.ApplyMode()
	-- The window: its OnShow marks its layout and its tab; a window that was shown already refreshes its tab here.
	f:Show()
	Timing.Mark("window")
	if wasShown then
		AHFrame.RefreshTab()
		Timing.Mark("tab")
	end
	-- The buy lists window opens with the browse window, docked beside it as with the Auction House, and stays open until it closes.
	if Agio.UI.QuickBuyList then
		Agio.UI.QuickBuyList.Show()
	end
	Timing.Mark("lists")
	-- An index built already (the prewarm at login, or the last session) is listed at once; a missing one is built in frames,
	-- and the window waits for it (BROWSE_INDEX_CHANGED lists it when it is ready). Its items learned since join it.
	local index = BrowseIndex.Peek()
	if index then
		BrowseIndex.StartJoin("browse_open")
	else
		BrowseIndex.StartPrewarm(function()
			if Agio.Events and Agio.Events.Emit then
				Agio.Events.Emit("BROWSE_INDEX_CHANGED", 0)
			end
		end, { browse = true })
	end
	Timing.Mark("index")
	-- The data (price history, browse index and top sellers) is prepared on the first opening in small steps per frame,
	-- out of combat (Agio.Prewarm.Run). The browse index build starts immediately if missing so loading rows show right away.
	-- If a previous opening already started the data prewarm, Ensure is a no-op once loaded and retries otherwise.
	if not StartDataPrewarm("ah.browse", nil) then
		local function LoadHistory()
			if Agio.AH.IsBrowse() and Agio.HistoryStore and type(Agio.HistoryStore.Ensure) == "function" then
				Agio.SafeCall("ah", "history.ensure", Agio.HistoryStore.Ensure, "ah.browse")
			end
		end
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(0, LoadHistory)
		else
			LoadHistory()
		end
	end
	Timing.Mark("history")
	Timing.Finish()
	-- The timing line of the opening is the one a player gets; this line is for development.
	Agio.Log("debug", "ah", "browse.open", "Browse Auction House opened: no auction house is open", {
		items = index and index.count or 0,
		named = index and index.named or 0,
		missing = index and #index.missing or 0,
		ready = index ~= nil,
		indexMs = index and index.buildMs or 0,
		indexLongestSliceMs = math.floor(BrowseIndex.LongestSliceMs() + 0.5),
		house = Agio.AH.PlayerHouseKey() or "unknown",
	}, math.floor(NowMs() - t0 + 0.5))
	return true
end

Agio.Modules.RegisterMinimapMenuEntry({
	key = "ah",
	ns = "ah",
	labelKey = "menu_browse",
	tagKey = "menu_tag_sync",
	icon = "menu_auction",
	order = 10,
	onClick = function()
		Agio.SafeCall("ah", "browse.open", AHFrame.OpenBrowse)
	end,
})
