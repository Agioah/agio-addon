local Agio = _G.Agio or {}
_G.Agio = Agio
local GridHScroll = Agio.UI.GridHScroll

local AuctionsView = {}
Agio.UI.AuctionsView = AuctionsView

-- The zones the guided tour lights (UI/Tours/Auctions.lua), of the view built last: one My Auctions view per window.
local lastTourParts = nil

--- The zones of the view built last for the guided tour, or nil before it is built.
---@return table|nil
function AuctionsView.GetTourParts()
	return lastTourParts
end

local ROW_HEIGHT = 26
-- Left edge of the pinned item name, and its minimum width when the columns scroll.
local ITEM_LEFT = 34
local SCROLL_GUTTER = 10 -- the room the vertical bar takes at the right of the rows
local ITEM_MIN_W = 150
local ITEM_MIN_W_COMPACT = 120
-- Seconds one item search may stay unanswered: the watchdog of that step then retries it, or gives the item up.
local SEARCH_TIMEOUT_SEC = 8

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		filter_all = { es = "Todas", en = "All" },
		filter_active = { es = "Activas", en = "Active" },
		filter_sold = { es = "Vendidas", en = "Sold" },
		col_item = { es = "OBJETO", en = "ITEM" },
		col_qty = { es = "CANT.", en = "QTY" },
		col_unit = { es = "UNITARIO", en = "UNIT" },
		col_price = { es = "TU PRECIO", en = "YOUR PRICE" },
		col_time = { es = "TIEMPO", en = "TIME" },
		col_status = { es = "ESTADO", en = "STATUS" },
		empty_active = { es = "No tienes subastas activas.", en = "You have no active auctions." },
		empty_sold = { es = "No tienes subastas vendidas pendientes de cobro.", en = "You have no sold auctions waiting to be collected." },
		empty_all = { es = "No tienes subastas.", en = "You have no auctions." },
		btn_cancel = { es = "Cancelar", en = "Cancel" },
		auctions_title = { es = "Mis Subastas", en = "My Auctions" },
		transit_label = { es = "En camino", en = "In transit" },
		listed_label = { es = "En venta", en = "Listed" },
		status_in_transit = { es = "En camino", en = "In transit" },
		transit_tip_title = { es = "Oro en camino", en = "Gold in transit" },
		transit_tip_body = {
			es = "Subastas vendidas pendientes de cobro en el buzón.",
			en = "Sold auctions whose gold is still waiting in the mailbox.",
		},
		listed_tip_title = { es = "Valor en venta", en = "Value listed" },
		listed_tip_body = {
			es = "Valor de tus subastas activas: cantidad × precio unitario. No incluye las vendidas.",
			en = "Value of your active auctions: quantity × unit price. Sold auctions are not included.",
		},
		scan_start = { es = "Undercuts", en = "Undercuts" },
		scan_stop = { es = "Detener", en = "Stop" },
		scan_done = {
			es = "Escaneo terminado: %d escaneados, %d sin datos.",
			en = "Scan finished: %d scanned, %d without data.",
		},
		status_undercut = { es = "Undercut", en = "Undercut" },
		status_cheapest = { es = "Más barato", en = "Cheapest" },
		status_sold = { es = "Vendido", en = "Sold" },
		status_unknown = { es = "Sin escanear", en = "Not scanned" },
		status_nodata = { es = "Sin datos", en = "No data" },
		summary_active = { es = "Activas: %d", en = "Active: %d" },
		summary_sold = { es = "Vendidas: %d", en = "Sold: %d" },
		summary_compact = { es = "%d activas · %d vendidas", en = "%d active · %d sold" },
		summary_undercut = { es = "%d undercut", en = "%d undercut" },
		summary_cheapest = { es = "%d más barato", en = "%d cheapest" },
		summary_unknown = { es = "%d sin escanear", en = "%d not scanned" },
		summary_nodata = { es = "%d sin datos", en = "%d no data" },
		scan_no_auctions = {
			es = "No tienes subastas activas que escanear.",
			en = "You have no active auctions to scan.",
		},
		scan_unreadable = {
			es = "No se pudieron leer las subastas.",
			en = "The auctions could not be read.",
		},
	})
end

local function AText(key, ...)
	return Agio.Strings and Agio.Strings.T("ah", key, ...) or tostring(key)
end

-- Text of one row's scan state. "unknown" is an item the scan has not reached yet; "nodata" one it could not read.
local STATUS_KEYS = { cheapest = "status_cheapest", undercut = "status_undercut", nodata = "status_nodata" }
local STATUS_COLOURS = { cheapest = "|cff0CD29D", undercut = "|cffFF4D4D", nodata = "|cff888888", unknown = "|cff888888" }

local function StatusText(st)
	local colour = STATUS_COLOURS[st] or STATUS_COLOURS.unknown
	return colour .. AText(STATUS_KEYS[st] or "status_unknown") .. "|r"
end

local function DescribeKey(arg)
	if type(arg) == "table" and Agio.AH and Agio.AH.Api then
		return Agio.AH.Api.KeyString(arg)
	end
	return tostring(arg)
end

--- A row of the active or sold auctions list (pooled): the item, its stack and unit prices, its time, its status and its cancel button.
---@class AHAuctionRow: Frame
---@field _auc table|nil the auction the row shows
---@field _bg Texture
---@field _ico Texture
---@field _name FontString
---@field _tipHit Frame
---@field _view Frame
---@field _qty FontString
---@field _perUnit FontString
---@field _unit FontString
---@field _time FontString
---@field _status FontString
---@field _cancel Button

---@class AuctionsViewFrame: Frame
---@field OnCountChanged fun()|nil called when the number of active auctions changes
---@field GetScan fun(self: AuctionsViewFrame): table|nil
---@field QuickRefresh fun(self: AuctionsViewFrame)
---@field CancelParkedQuery fun(self: AuctionsViewFrame, reason: string): any
---@field Refresh fun(self: AuctionsViewFrame)

---@param parent Frame
---@return Frame
function AuctionsView.Create(parent)
	local Theme = Agio.Theme
	local Scan = Agio.MODULES and Agio.MODULES.UndercutScan
	local Owned = Agio.MODULES and Agio.MODULES.OwnedAuctions

	local root = CreateFrame("Frame", nil, parent) --[[@as AuctionsViewFrame]]
	root:SetAllPoints()
	Theme.Paint(root, "panel")

	local rows = {}
	local ownedList = {}
	local scrollOffset = 0
	local visibleRows = 10
	local filterKey = "all"
	local filterControl = nil
	local transitHit, transitTxt
	local listedHit, listedTxt
	local Render

	-- Section header (prototype `.hd`): the title and, right under it, the totals as a plain subtitle
	-- ("En camino: <gold> · En venta: <gold>"). The totals explain themselves on hover and are not clickable: the
	-- filter bar below does the filtering.
	local titleFs = Theme.CreateText(root, "h2", "text")
	titleFs:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -6)
	titleFs:SetJustifyH("LEFT")
	titleFs:SetWordWrap(false)
	Agio.Theme.Text.SetComposed(titleFs, function() return AText("auctions_title") end)

	local subRow = CreateFrame("Frame", nil, root)
	subRow:SetPoint("TOPLEFT", titleFs, "BOTTOMLEFT", 0, -2)
	subRow:SetPoint("RIGHT", root, "RIGHT", -8, 0)

	-- One hover region per total: its text is the label in the subtitle colour and the gold in the coin colours.
	local function CreateTotal(tipTitle, tipBody)
		local hit = CreateFrame("Frame", nil, subRow)
		hit:SetPoint("TOP", subRow, "TOP", 0, 0)
		hit:SetPoint("BOTTOM", subRow, "BOTTOM", 0, 0)
		hit:EnableMouse(true)
		local fs = Theme.CreateText(hit, "small", "dim")
		fs:SetPoint("LEFT", hit, "LEFT", 0, 0)
		fs:SetJustifyH("LEFT")
		fs:SetWordWrap(false)
		hit:SetScript("OnEnter", function()
			if _G.GameTooltip then
				_G.GameTooltip:SetOwner(hit, "ANCHOR_BOTTOMLEFT")
				_G.GameTooltip:SetText(AText(tipTitle), 1, 1, 1)
				_G.GameTooltip:AddLine(AText(tipBody), 0.85, 0.85, 0.85, true)
				_G.GameTooltip:Show()
			end
		end)
		hit:SetScript("OnLeave", function()
			if _G.GameTooltip then _G.GameTooltip:Hide() end
		end)
		return hit, fs
	end
	transitHit, transitTxt = CreateTotal("transit_tip_title", "transit_tip_body")
	transitHit:SetPoint("LEFT", subRow, "LEFT", 0, 0)
	local subSep = Theme.CreateText(subRow, "small", "dim")
	subSep:SetPoint("LEFT", transitHit, "RIGHT", 0, 0)
	subSep:SetText(" · ")
	listedHit, listedTxt = CreateTotal("listed_tip_title", "listed_tip_body")
	listedHit:SetPoint("LEFT", subSep, "RIGHT", 0, 0)

	-- Filter bar (prototype `.au-top`): Todas | Activas | Vendidas, the counts, and the Undercuts button at the right.
	local topBar = CreateFrame("Frame", nil, root)
	topBar:SetHeight(24)

	-- Segmented filter: Todas | Activas | Vendidas. Same button height and gap as the mode
	-- switcher of the Buy view; the widths follow the label and the global text size.
	if Agio.Kit and type(Agio.Kit.CreateSegmented) == "function" then
		filterControl = Agio.Kit.CreateSegmented(topBar, {
			height = 20,
			activeKey = "all",
			options = {
				{ key = "all", label = AText("filter_all") },
				{ key = "active", label = AText("filter_active") },
				{ key = "sold", label = AText("filter_sold") },
			},
			onSelect = function(key)
				filterKey = key
				scrollOffset = 0
				if Render then
					Render()
				end
			end,
		})
	end
	if filterControl then
		filterControl.frame:SetPoint("LEFT", topBar, "LEFT", 0, 0)
	end

	-- The counts: "Activas: N · Vendidas: N · N undercut · N más barato · N sin escanear · N sin datos".
	local summaryTxt = Theme.CreateText(topBar, "muted", 10)
	if filterControl then
		summaryTxt:SetPoint("LEFT", filterControl.frame, "RIGHT", 12, 0)
	else
		summaryTxt:SetPoint("LEFT", 2, 0)
	end
	summaryTxt:SetJustifyH("LEFT")
	summaryTxt:SetWordWrap(false)

	-- One toggle button with a fixed size: "Undercuts" starts the scan, "Detener" stops it.
	local SCAN_W = 96
	local scanBtn = Theme.Button.Create(topBar, { text = AText("scan_start"), width = SCAN_W, height = 20, onClick = function() end })
	scanBtn:SetPoint("RIGHT", 0, 0)
	summaryTxt:SetPoint("RIGHT", scanBtn, "LEFT", -10, 0)

	local function Measure(fs, key, fallback)
		if fs and type(fs[key]) == "function" then
			local ok, v = Agio.SafeCall("ah.auctions", "text.measure", fs[key], fs)
			if ok and tonumber(v) then
				return tonumber(v)
			end
		end
		return fallback
	end

	-- The width of a total follows its registered text (GetStringWidth), so a larger font never overlaps.
	local function FitTotal(hit, fs)
		hit:SetWidth(math.max(24, math.ceil(Measure(fs, "GetStringWidth", 0)) + 2))
	end

	-- The header's height follows the live font sizes: the filter bar sits right under the subtitle.
	local function LayoutHeader()
		FitTotal(transitHit, transitTxt)
		FitTotal(listedHit, listedTxt)
		local subH = math.max(12, math.ceil(Measure(transitTxt, "GetStringHeight", 12)))
		subRow:SetHeight(subH)
		local titleH = math.max(16, math.ceil(Measure(titleFs, "GetStringHeight", 20)))
		local top = 6 + titleH + 2 + subH + 8
		topBar:ClearAllPoints()
		topBar:SetPoint("TOPLEFT", root, "TOPLEFT", 8, -top)
		topBar:SetPoint("TOPRIGHT", root, "TOPRIGHT", -8, -top)
	end

	-- The counts are renders (see Agio.Theme.Text.SetComposed): they follow the language. When the full line does not
	-- fit between the filter and the button, the short form ("N activas · N vendidas") is shown, else nothing.
	local summaryFull, summaryCompact = function() return "" end, function() return "" end
	local function FitSummary()
		summaryTxt:Show()
		Agio.Theme.Text.SetComposed(summaryTxt, summaryFull)
		local barW = tonumber(topBar:GetWidth()) or 0
		if barW <= 0 then
			return
		end
		local fw = (filterControl and tonumber(filterControl.frame:GetWidth())) or 0
		local avail = barW - fw - SCAN_W - 22
		if avail <= 0 then
			summaryTxt:Hide()
			return
		end
		if Measure(summaryTxt, "GetStringWidth", 0) > avail then
			Agio.Theme.Text.SetComposed(summaryTxt, summaryCompact)
			if Measure(summaryTxt, "GetStringWidth", 0) > avail then
				summaryTxt:Hide()
			end
		end
	end

	local function LayoutTopBar()
		LayoutHeader()
		FitSummary()
	end
	LayoutHeader()
	topBar:SetScript("OnSizeChanged", LayoutTopBar)
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(LayoutTopBar)
	end

	local hdr = CreateFrame("Frame", nil, root)
	hdr:SetHeight(22)
	hdr:SetPoint("TOPLEFT", topBar, "BOTTOMLEFT", 0, -4)
	hdr:SetPoint("TOPRIGHT", topBar, "BOTTOMRIGHT", 0, -4)
	hdr:SetClipsChildren(true)
	Theme.Paint(hdr, "table.header")
	-- The columns after the item name scroll inside this clipped view when the grid is wider than the window.
	local hdrView = CreateFrame("Frame", nil, hdr)
	hdrView:SetClipsChildren(true)

	local cItem = Theme.CreateText(hdr, "colhead")
	cItem:SetPoint("LEFT", ITEM_LEFT, 0)
	cItem:SetText(AText("col_item"))

	local cQty = Theme.CreateText(hdrView, "colhead")
	cQty:SetText(AText("col_qty"))

	local cPerUnit = Theme.CreateText(hdrView, "colhead")
	cPerUnit:SetText(AText("col_unit"))

	local cUnit = Theme.CreateText(hdrView, "colhead")
	cUnit:SetText(AText("col_price"))

	local cTime = Theme.CreateText(hdrView, "colhead")
	cTime:SetText(AText("col_time"))

	local cStatus = Theme.CreateText(hdrView, "colhead")
	cStatus:SetText(AText("col_status"))

	-- A hidden text with the font of the status cells: the status column is as wide as its longest label, so a status
	-- shown later ("Sin escanear", "En camino", "Más barato") never comes out cut at any font size.
	local statusProbe = Theme.CreateText(hdrView, "cell")
	statusProbe:Hide()
	local STATUS_LABELS = { "status_undercut", "status_cheapest", "status_unknown", "status_nodata", "status_in_transit" }
	local function LongestStatusWidth()
		local w = 0
		for _, key in ipairs(STATUS_LABELS) do
			statusProbe:SetText(Agio.Strings.T("ah", key))
			w = math.max(w, Agio.Theme.Text.Measure(statusProbe, 0))
		end
		return w
	end

	local listBox = CreateFrame("Frame", nil, root)
	listBox:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT", 0, -4)
	listBox:SetPoint("BOTTOMRIGHT", -8, 8)
	listBox:SetClipsChildren(true)
	listBox:EnableMouseWheel(true)
	Theme.Paint(listBox, "inset")

	-- The prototype's .empty of the table: the info icon over the caption, in the middle of the area under the header.
	local emptyState = Agio.UI.OfferGrid.CreateListEmpty(listBox)

	local scan = (Scan and Scan.New()) or nil
	local listScrollBar = Agio.UI and Agio.UI.CreateSlimScrollBar and Agio.UI.CreateSlimScrollBar(listBox, {
		width = 5,
		onScroll = function(offset)
			local nextOff = math.floor((offset or 0) + 0.5)
			if nextOff ~= scrollOffset then
				scrollOffset = nextOff
				if Render then Render() end
			end
		end,
	})
	if listScrollBar then
		listScrollBar:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", -2, -2)
		listScrollBar:SetPoint("BOTTOMRIGHT", listBox, "BOTTOMRIGHT", -2, 2)
		listScrollBar:SetFrameLevel(listBox:GetFrameLevel() + 5)
	end

	---@param auc table
	---@return number|nil
	local function IconFor(auc)
		if auc.icon and auc.icon ~= 0 then
			return auc.icon
		end
		local id = tonumber(auc.itemId)
		if not id or id <= 0 then
			return nil
		end
		if Agio.Client.Has("GetItemInfoInstant") then
			-- GetItemInfoInstant returns itemID, type, subType, equipLoc, icon: the icon is the 5th value.
			local ok, icon = Agio.SafeCall("ah.auctions", "item.iconInstant", function()
				return select(5, Agio.Client.GetItemInfoInstant(id))
			end)
			if ok and type(icon) == "number" and icon ~= 0 then
				return icon
			end
		end
		if Agio.Client.Has("GetItemInfo") then
			local ok, _, _, _, _, _, _, _, _, _, icon = Agio.SafeCall("ah.auctions", "item.icon", Agio.Client.GetItemInfo, id)
			if ok and type(icon) == "number" and icon ~= 0 then
				return icon
			end
		end
		return nil
	end

	-- Request item data for every owned item so names and icons resolve on first paint.
	local function PreloadItemData()
		if not Agio.Client.Has("RequestLoadItemDataByID") then
			return
		end
		local seen = {}
		for i = 1, #ownedList do
			local id = ownedList[i].itemId
			if id and id > 0 and not seen[id] then
				seen[id] = true
				Agio.SafeCall("ah.auctions", "preload", Agio.Client.RequestLoadItemDataByID, id)
			end
		end
	end

	local function MeasureHeader(fs, fallback)
		if fs and type(fs.GetStringWidth) == "function" then
			local ok, w = Agio.SafeCall("ah.auctions", "header.width", fs.GetStringWidth, fs)
			if ok then
				return math.max(fallback, math.ceil(tonumber(w) or 0))
			end
		end
		return fallback
	end

	-- Horizontal scroll of the columns: the item name stays pinned on the left and the other columns move inside a
	-- clipped view, in the header and in every row. The Cancelar button is pinned at the right, outside that view.
	local hScrollOffset = 0
	local hBar = nil

	-- Width of the widest text of a column: its header and the rendered rows.
	local function ColumnWidth(hdrFs, cellKey, fallback)
		local w = MeasureHeader(hdrFs, fallback)
		for i = 1, #rows do
			local row = rows[i]
			local cell = row[cellKey]
			if row:IsShown() and cell and type(cell.GetStringWidth) == "function" then
				local ok, cw = Agio.SafeCall("ah.auctions", "cell.width", cell.GetStringWidth, cell)
				if ok then
					w = math.max(w, math.ceil(tonumber(cw) or 0))
				end
			end
		end
		return w
	end

	local lastListW = -1
	local renderFont = nil -- the cell font the last render measured the row names at
	local layoutBusy = false
	local function CurrentFontKey()
		local path, size = cItem:GetFont()
		return tostring(path or "") .. ":" .. tostring(size or "")
	end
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
	local function LayoutColumns()
		-- The columns are laid out on the width a row keeps when the vertical bar shows (rows stop SCROLL_GUTTER px short of the
		-- list's right edge then): the last column is never clipped by a row's view, with or without the bar.
		local boxW = listBox:GetWidth() or 720
		local widthChanged = math.abs(boxW - lastListW) > 0.5
		lastListW = boxW
		local w = boxW - SCROLL_GUTTER
		local compact = w < 620
		local gap = compact and 10 or 14
		local align = Agio.Kit.GetGridTextAlign()
		local headerAlign = Agio.Kit.GetGridHeaderAlign()
		local reserve = compact and 84 or 100
		-- Right-anchored when everything fits, measured from the live header text and the rendered values so the
		-- global font size can never make two neighbours overlap. The Cancelar button keeps its slot at the right.
		local qtyW = ColumnWidth(cQty, "_qty", 38)
		local perUnitW = ColumnWidth(cPerUnit, "_perUnit", compact and 74 or 82)
		local unitW = ColumnWidth(cUnit, "_unit", compact and 74 or 82)
		local timeW = ColumnWidth(cTime, "_time", compact and 52 or 58)
		local statusW = math.max(ColumnWidth(cStatus, "_status", compact and 64 or 72), LongestStatusWidth() + 4)
		local widths = { qtyW, perUnitW, unitW, timeW, statusW }
		local planWidths = {}
		for i = 1, #widths do
			planWidths[i] = widths[i] + gap
		end
		local itemMin = compact and ITEM_MIN_W_COMPACT or ITEM_MIN_W
		local plan = GridHScroll.Plan(ITEM_LEFT + itemMin + gap, planWidths, w - reserve)
		GridHScroll.Report("auctions", plan)
		local scrollW = 0
		for i = 1, #planWidths do
			scrollW = scrollW + planWidths[i]
		end

		local colX, itemW, viewLeft = {}, itemMin, ITEM_LEFT + itemMin + gap
		if plan.fits then
			local x = w - reserve
			for i = #widths, 1, -1 do
				x = x - widths[i]
				colX[i] = x
				x = x - gap
			end
			viewLeft = colX[1]
			itemW = viewLeft - gap - ITEM_LEFT
		else
			local x = viewLeft
			for i = 1, #widths do
				colX[i] = x
				x = x + planWidths[i]
			end
		end
		hScrollOffset = GridHScroll.ClampOffset(hScrollOffset, plan.maxOffset)
		if hBar then
			hBar:SetRange(scrollW, plan.viewW)
			hBar:SetOffset(hScrollOffset, true)
			hBar:SetShown(not plan.fits)
		end
		-- The rows stop above the bar while the columns scroll.
		listBox:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -8, plan.fits and 8 or (8 + GridHScroll.BAR_H + 4))
		visibleRows = math.max(1, math.floor(((listBox:GetHeight() or 300) - 2) / ROW_HEIGHT))

		hdrView:ClearAllPoints()
		hdrView:SetPoint("TOPLEFT", hdr, "TOPLEFT", viewLeft, 0)
		hdrView:SetPoint("BOTTOMRIGHT", hdr, "BOTTOMRIGHT", -(reserve + SCROLL_GUTTER), 0)

		cItem:ClearAllPoints()
		cItem:SetPoint("LEFT", hdr, "LEFT", ITEM_LEFT, 0)
		cItem:SetWidth(itemW)
		cItem:SetWordWrap(false)
		Agio.Theme.Text.SetAlign(cItem, headerAlign)
		local headers = { cQty, cPerUnit, cUnit, cTime, cStatus }
		for i = 1, #headers do
			local fs = headers[i]
			fs:ClearAllPoints()
			fs:SetPoint("LEFT", hdrView, "LEFT", GridHScroll.CellX(colX[i], viewLeft, hScrollOffset), 0)
			fs:SetWidth(widths[i])
			Agio.Theme.Text.SetAlign(fs, headerAlign)
		end

		for i = 1, #rows do
			local row = rows[i]
			row._view:ClearAllPoints()
			row._view:SetPoint("TOPLEFT", row, "TOPLEFT", viewLeft, 0)
			row._view:SetPoint("BOTTOMRIGHT", row, "BOTTOMRIGHT", -reserve, 0)
			local cells = { row._qty, row._perUnit, row._unit, row._time, row._status }
			for j = 1, #cells do
				local cell = cells[j]
				cell:ClearAllPoints()
				cell:SetPoint("LEFT", row._view, "LEFT", GridHScroll.CellX(colX[j], viewLeft, hScrollOffset), 0)
				cell:SetWidth(widths[j])
				Agio.Theme.Text.SetAlign(cell, align)
			end
			row._name:SetJustifyH("LEFT")
			row._name:ClearAllPoints()
			row._name:SetPoint("LEFT", row, "LEFT", ITEM_LEFT, 0)
			row._name:SetWidth(itemW)
			if row:IsShown() and row._auc and itemW > 0 then
				Theme.FitText(row._name, row._auc.name or "", itemW)
			end
		end
		return widthChanged
	end
	if Theme.OnFontsChanged then
		Theme.OnFontsChanged(function()
			GuardedLayout(function()
				LayoutColumns()
				-- A size change reported while the new font was being applied may already have redrawn the rows.
				if renderFont ~= CurrentFontKey() then
					Render()
				end
			end)
		end)
	end

	local shownActive = nil
	local function RenderNow()
		ownedList = Agio.AH.Query.GetOwnedList()
		PreloadItemData()

		local activeList = Owned and Owned.Filter(ownedList, "active") or ownedList
		local soldList = Owned and Owned.Filter(ownedList, "sold") or {}
		local visibleList = Owned and Owned.Filter(ownedList, filterKey) or ownedList

		-- Every active auction counts once: before a scan reaches it, it is "sin escanear".
		local nActive, nSold = #activeList, #soldList
		if shownActive ~= nActive then
			shownActive = nActive
			if root.OnCountChanged then root.OnCountChanged() end
		end
		local undercut, cheapest, unknown, nodata = 0, 0, nActive, 0
		if Scan and scan then
			undercut, cheapest, unknown, nodata = Scan.Summary(scan, activeList)
		end
		-- Each part is a render with its values captured: the counts are composed again in the current language. They are
		-- plain text in the filter bar; the colours of the states are in the rows.
		local summaryParts = {
			function() return AText("summary_active", nActive) end,
			function() return AText("summary_sold", nSold) end,
			function() return AText("summary_undercut", undercut) end,
			function() return AText("summary_cheapest", cheapest) end,
			function() return AText("summary_unknown", unknown) end,
			function() return AText("summary_nodata", nodata) end,
		}

		summaryFull = function()
			local out = {}
			for i = 1, #summaryParts do
				out[i] = summaryParts[i]()
			end
			return table.concat(out, " · ")
		end
		summaryCompact = function() return AText("summary_compact", nActive, nSold) end

		local inTransit = Owned and Owned.InTransitTotal(ownedList) or 0
		Agio.Theme.Text.SetComposed(transitTxt, function()
			return AText("transit_label") .. ": " .. Agio.Money.Format(inTransit)
		end)
		local listed = Owned and Owned.ActiveListedTotal(ownedList) or 0
		Agio.Theme.Text.SetComposed(listedTxt, function()
			return AText("listed_label") .. ": " .. Agio.Money.Format(listed)
		end)
		LayoutTopBar()

		visibleRows = math.max(1, math.floor(((listBox:GetHeight() or 300) - 2) / ROW_HEIGHT))
		local maxOffset = math.max(0, #visibleList - visibleRows)
		if scrollOffset > maxOffset then scrollOffset = maxOffset end
		if scrollOffset < 0 then scrollOffset = 0 end

		if listScrollBar then
			listScrollBar:SetRange(#visibleList, visibleRows)
			listScrollBar:SetOffset(scrollOffset, true)
		end
		local rightPad = (listScrollBar and #visibleList > visibleRows) and -(SCROLL_GUTTER - 1) or -1

		for i = 1, #rows do
			rows[i]:Hide()
		end

		if #visibleList == 0 then
			LayoutColumns()
			renderFont = CurrentFontKey()
			local caption = AText("empty_all")
			if filterKey == "sold" then
				caption = AText("empty_sold")
			elseif filterKey == "active" then
				caption = AText("empty_active")
			end
			emptyState:Set(caption, "info")
			return
		end
		emptyState:Set(nil)

		for slot = 1, math.min(visibleRows, #visibleList) do
			local idx = slot + scrollOffset
			local auc = visibleList[idx]
			local row = rows[slot]
			if not auc then break end
			if not row then
				row = CreateFrame("Frame", nil, listBox)
				---@cast row AHAuctionRow
				row:SetHeight(ROW_HEIGHT)
				row._bg = row:CreateTexture(nil, "BACKGROUND")
				row._bg:SetAllPoints()
				row._ico = row:CreateTexture(nil, "ARTWORK")
				row._ico:SetSize(18, 18)
				row._ico:SetPoint("LEFT", 8, 0)
				row._ico:SetTexCoord(0.08, 0.92, 0.08, 0.92)
				row._name = Theme.CreateText(row, "cell")
				row._name:SetJustifyH("LEFT")
				row._name:SetWordWrap(false)
				row._tipHit = CreateFrame("Frame", nil, row)
				row._tipHit:SetPoint("TOPLEFT", row._ico, "TOPLEFT", 0, 2)
				row._tipHit:SetPoint("BOTTOMRIGHT", row._name, "BOTTOMRIGHT", 0, -2)
				row._tipHit:EnableMouse(true)
				row._tipHit:SetScript("OnEnter", function(self)
					local a = row._auc
					if a and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
						Agio.Kit.ShowItemTooltip(self, a)
					end
				end)
				row._tipHit:SetScript("OnLeave", function()
					if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
						Agio.Kit.HideItemTooltip()
					end
				end)
				row._view = CreateFrame("Frame", nil, row)
				row._view:SetClipsChildren(true)
				row._qty = Theme.CreateText(row._view, "cell")
				row._perUnit = Theme.CreateText(row._view, "cell")
				row._unit = Theme.CreateText(row._view, "cell")
				row._time = Theme.CreateText(row._view, "cell")
				row._status = Theme.CreateText(row._view, "cell")
				row._cancel = Theme.Button.Create(row, { text = AText("btn_cancel"), width = 68, height = 19 })
				row._cancel:SetPoint("RIGHT", -8, 0)
				rows[slot] = row
			end

			row._auc = auc
			row:ClearAllPoints()
			row:SetPoint("TOPLEFT", listBox, "TOPLEFT", 1, -((slot - 1) * ROW_HEIGHT) - 1)
			row:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", rightPad, -((slot - 1) * ROW_HEIGHT) - 1)

			Agio.Theme.Stripe(row._bg, idx % 2 == 0, 0.22, 0.10)
			local r, g, b = Theme.QualityColor(auc.quality)
			-- one line: a name that does not fit the item column ends with an ellipsis (the prototype td rule);
			-- LayoutColumns() re-applies FitText with the resolved itemW right after this loop.
			row._name:SetText(auc.name or "")
			row._name:SetTextColor(r, g, b, 1)
			local icon = IconFor(auc)
			row._ico:SetTexture(icon or 134400)
			row._ico:SetShown(true)
			row._qty:SetText(tostring(auc.qty or 1))
			local total = Owned and Owned.Gross(auc) or (tonumber(auc.unitPrice) or 0) * math.max(1, tonumber(auc.qty) or 1)
			local perUnit = Owned and Owned.UnitPrice(auc) or tonumber(auc.unitPrice) or 0
			row._unit:SetText(Agio.Money.FormatCompact(total))
			row._perUnit:SetText(Agio.Money.FormatCompact(perUnit))

			-- Sold rows: subtle alpha on the content only (icon, name, quantity, unit and total keep
			-- their quality colour); "Vendido"/"En camino" stay crisp and the row goes back to
			-- alpha 1 whenever the slot is reused for an active auction.
			local contentAlpha = (Owned and Owned.ContentAlpha(auc)) or 1
			local highlightAlpha = (Owned and Owned.HighlightAlpha(auc)) or 1
			row:SetAlpha(1)
			row._name:SetAlpha(contentAlpha)
			row._qty:SetAlpha(contentAlpha)
			row._unit:SetAlpha(contentAlpha)
			row._perUnit:SetAlpha(contentAlpha)
			row._ico:SetAlpha(contentAlpha)
			row._time:SetAlpha(highlightAlpha)
			row._status:SetAlpha(highlightAlpha)
			if row._ico.SetDesaturated then
				row._ico:SetDesaturated(false)
			end

			local sold = Owned and Owned.IsSold(auc) or false
			if sold then
				local green = Theme.Token("good")
				row._time:SetText(AText("status_sold"))
				row._time:SetTextColor(green[1], green[2], green[3], green[4] or 1)
				row._status:SetText(Agio.Strings.T("ah", "status_in_transit"))
				row._status:SetTextColor(green[1], green[2], green[3], green[4] or 1)
				row._cancel:Hide()
				if row._cancel.EnableMouse then
					row._cancel:EnableMouse(false)
				end
				row._cancel:SetScript("OnClick", nil)
			else
				local muted = Theme.Token("muted")
				row._time:SetText(auc.timeLeft or "8h")
				row._time:SetTextColor(muted[1], muted[2], muted[3], muted[4] or 1)

				local st = auc.status
				if Scan and scan and Scan.HasOutcome(scan) then
					st = Scan.Status(scan, auc)
				end
				Agio.Theme.Text.SetComposed(row._status, function() return StatusText(st) end)
				row._status:SetTextColor(1, 1, 1, 1)

				row._cancel:Show()
				if row._cancel.EnableMouse then
					row._cancel:EnableMouse(true)
				end
				row._cancel:SetScript("OnClick", function()
					-- The one door of a cancellation (Post.Cancel): one click outside Ask Mode, the Ask Mode confirmation first. The
					-- accounting records the cancellation with the item, the quantity and the unit price of this auction.
					local itemId = tonumber(auc.itemId) or 0
					local itemKey = itemId > 0 and ("i:" .. tostring(itemId)) or nil
					Agio.AH.Post.Cancel({ auctionID = auc.id, itemKey = itemKey, name = auc.name, qty = auc.qty, unitPrice = auc.unitPrice })
				end)
			end
			row:Show()
		end
		LayoutColumns()
		renderFont = CurrentFontKey()
	end
	Render = RenderNow

	listBox:SetScript("OnSizeChanged", function()
		Agio.Theme.Window.Resized(listBox, "auctions.list", function()
			GuardedLayout(function()
				local prev = visibleRows
				local widthChanged = LayoutColumns()
				if visibleRows ~= prev or widthChanged then
					Render()
				end
			end)
		end)
	end)
	-- The bar under the rows: shown only while the columns are wider than the grid.
	hBar = GridHScroll.CreateBar(root, {
		onScroll = function(off)
			hScrollOffset = off
			LayoutColumns()
		end,
	})
	hBar:SetPoint("BOTTOMLEFT", root, "BOTTOMLEFT", 8, 8)
	hBar:SetPoint("BOTTOMRIGHT", root, "BOTTOMRIGHT", -8, 8)
	listBox:SetScript("OnMouseWheel", function(_, delta)
		-- Shift + wheel scrolls the columns horizontally, the wheel alone the rows.
		if _G.IsShiftKeyDown and _G.IsShiftKeyDown() then
			if hBar then hBar:SetOffset(hBar:GetOffset() - (delta * GridHScroll.WHEEL_STEP)) end
			return
		end
		scrollOffset = math.max(0, scrollOffset - delta)
		Render()
	end)

	-- The scan state of this view. `awaiting` is the one item search in flight, with its watchdog armed. `parked` is the
	-- one step that waits for the client to be ready (no timer). At most one of them is set; both end with the scan.
	local parked = nil
	local awaiting = nil
	local watchToken = 0
	local ownedRefreshDeferred = false
	local loggedPass = 1
	local Step, Send, OnStepFailed

	local function WaitedSeconds(p)
		return math.floor(math.max(0, (_G.GetTime and _G.GetTime() or 0) - (p.parkedAt or 0)) * 10 + 0.5) / 10
	end

	local function StepKey(entry)
		return Agio.AH.Api.KeyString(entry.itemKey)
	end

	-- The owned list is requested from the server only while no scan runs: a request made during a scan waits for its end.
	local function RequestOwned(reason)
		if scan and Scan.IsActive(scan) then
			if not ownedRefreshDeferred then
				Agio.Log("info", "ah.auctions", "owned.deferred", "Owned list refresh deferred until the undercut scan ends", {
					reason = reason,
				})
			end
			ownedRefreshDeferred = true
			return
		end
		Agio.AH.Query.QueryOwned(reason)
	end

	local function FlushOwnedRefresh()
		if ownedRefreshDeferred then
			ownedRefreshDeferred = false
			if root:IsShown() then
				Agio.AH.Query.QueryOwned("after_scan")
			end
		end
	end

	local function CancelWatchdog(step)
		local timer = step and step.timer
		if timer and type(timer.Cancel) == "function" then
			timer:Cancel()
		end
		if step then
			step.timer = nil
			step.token = nil
		end
	end

	-- One watchdog per step in flight: no answer within SEARCH_TIMEOUT_SEC makes the step fail (OnStepFailed). The
	-- callback acts only while its step is still the one in flight.
	local function ArmWatchdog(step)
		watchToken = watchToken + 1
		local token = watchToken
		step.token = token
		local function Fire()
			if awaiting ~= step or step.token ~= token then
				return
			end
			awaiting = nil
			step.timer = nil
			Agio.Log("warn", "ah.auctions", "undercut.watchdog", "Undercut item search got no answer in time", {
				idx = step.idx, total = Scan.Total(scan), key = StepKey(step.entry), pass = step.pass,
				attempt = step.sendAttempt, timeoutSec = SEARCH_TIMEOUT_SEC,
			})
			OnStepFailed(step, "timeout")
		end
		local timers = _G.C_Timer
		if timers and type(timers.NewTimer) == "function" then
			step.timer = timers.NewTimer(SEARCH_TIMEOUT_SEC, Fire)
		elseif timers and type(timers.After) == "function" then
			timers.After(SEARCH_TIMEOUT_SEC, Fire)
		end
	end

	-- Drops the step in flight and the parked one, cancelling the watchdog. Sends nothing.
	local function ClearSteps()
		CancelWatchdog(awaiting)
		awaiting = nil
		parked = nil
	end

	local function StopScan(finished)
		ClearSteps()
		if scan then
			scan.active = false
		end
		scanBtn._label:SetText(AText("scan_start"))
		Theme.SetButtonActive(scanBtn, false)
		if finished and scan then
			local scanned, unread = Scan.Counts(scan)
			Agio.Log("info", "ah.auctions", "undercut.done", "Undercut scan finished", {
				scanned = scanned, unread = unread, items = Scan.Total(scan),
			})
			Agio.Kit.Notify(AText("scan_done", scanned, unread), unread > 0 and "warn" or "success")
		end
		Render()
		FlushOwnedRefresh()
	end

	-- Ends the scan on purpose (view hidden, AH closed, tab left, the Stop button). A parked step is dropped silently.
	local function CancelUndercut(reason)
		local p = parked
		local a = awaiting
		local wasActive = scan and Scan.IsActive(scan)
		if not p and not a and not wasActive then
			return false
		end
		if p then
			Agio.Log("info", "ah.auctions", "undercut.retry.cancelled", "Parked undercut step dropped", {
				reason = reason, idx = p.idx, attempts = p.attempts, waitedSec = WaitedSeconds(p),
			})
		end
		if a then
			Agio.Log("info", "ah.auctions", "undercut.step.cancelled", "Undercut item search in flight dropped", {
				reason = reason, idx = a.idx, key = StepKey(a.entry), attempt = a.sendAttempt,
			})
		end
		if scan and wasActive then
			Agio.Log("info", "ah.auctions", "undercut.stop", "Undercut scan ended", { reason = reason, scanned = scan.idx, total = #scan.queue })
		end
		StopScan(false)
		return true
	end

	-- Puts one item search in flight: the step then waits for its answer under one watchdog.
	local function Launch(entry, idx, sendAttempt)
		local step = { entry = entry, idx = idx, sendAttempt = sendAttempt, pass = Scan.Pass(scan) }
		awaiting = step
		ArmWatchdog(step)
		Agio.Log("debug", "ah.auctions", "undercut.step.sent", "Undercut item search sent", {
			idx = idx, total = Scan.Total(scan), key = StepKey(entry), pass = step.pass, attempt = sendAttempt,
		})
	end

	-- Sends the item search of `entry`. A throttled or busy refusal parks this step (the same item, no skip); any other
	-- refusal stops the scan with one error toast. Nothing is re-quoted or bought.
	Send = function(entry, idx, sendAttempt)
		local sent, reason = Agio.AH.Query.SearchItem(entry.itemKey)
		if sent then
			Launch(entry, idx, sendAttempt)
			return
		end
		local total = Scan.Total(scan)
		if reason == Agio.Enums.PurchaseRefusal.THROTTLED or reason == Agio.Enums.PurchaseRefusal.BUSY then
			Agio.Log("warn", "ah.auctions", "undercut.refused", "Undercut scan step refused; the step is parked", {
				idx = idx, total = total, reason = reason,
			})
			parked = {
				entry = entry, idx = idx, sendAttempt = sendAttempt, attempts = 1,
				parkedAt = _G.GetTime and _G.GetTime() or 0, reason = reason,
			}
			Agio.Log("info", "ah.auctions", "undercut.parked", "Undercut scan step parked until the auction house is ready", {
				idx = idx, total = total, reason = reason,
			})
			return
		end
		Agio.Log("warn", "ah.auctions", "undercut.refused", "Undercut scan query refused; the scan stops", { idx = idx, total = total, reason = reason })
		StopScan(false)
		if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
			Agio.Kit.ShowRefusal(Agio.Enums.PurchaseRefusal.CALL_FAILED)
		end
	end

	-- Sends the next item of the current pass; the scan ends when no item is left in either pass.
	Step = function()
		if not scan then
			return
		end
		local entry, idx, pass = Scan.Next(scan)
		if not entry then
			StopScan(true)
			return
		end
		if pass ~= loggedPass then
			loggedPass = pass
			local _, count = Scan.Progress(scan)
			Agio.Log("info", "ah.auctions", "undercut.pass", "Undercut scan second pass: the items still unread are queried once", {
				pass = pass, items = count,
			})
		end
		Send(entry, idx, 1)
	end

	-- A step with no usable answer (watchdog, empty or unpriced read) is sent once more in the first pass. When that is
	-- spent, the item is marked "no data" and the scan moves on; the second pass queries it once more.
	OnStepFailed = function(step, reason)
		local allowed = (Scan.Pass(scan) == 1) and 2 or 1
		if step.sendAttempt < allowed then
			Agio.Log("warn", "ah.auctions", "undercut.step.retry", "Undercut item not read; the same item is searched again", {
				idx = step.idx, total = Scan.Total(scan), key = StepKey(step.entry), pass = step.pass,
				attempt = step.sendAttempt + 1, reason = reason,
			})
			Send(step.entry, step.idx, step.sendAttempt + 1)
			return
		end
		Scan.MarkNoData(scan, step.entry.itemKey)
		Agio.Log("warn", "ah.auctions", "undercut.step.nodata", "Undercut item could not be read; the scan moves on", {
			idx = step.idx, total = Scan.Total(scan), key = StepKey(step.entry), pass = step.pass,
			attempts = step.sendAttempt, reason = reason,
		})
		Step()
		Render()
	end

	-- AH_THROTTLE_READY: the parked step is sent again, for the same item at the same index (Scan.Next is not called).
	local function ResumeParked()
		local p = parked
		if not p or not scan or not Scan.IsActive(scan) then
			return
		end
		local sent, reason = Agio.AH.Query.SearchItem(p.entry.itemKey)
		if sent then
			parked = nil
			Launch(p.entry, p.idx, p.sendAttempt)
			Agio.Log("info", "ah.auctions", "undercut.retry", "Parked undercut step sent on readiness", {
				idx = p.idx, attempts = p.attempts, waitedSec = WaitedSeconds(p), outcome = "sent",
			})
			return
		end
		if reason == Agio.Enums.PurchaseRefusal.THROTTLED or reason == Agio.Enums.PurchaseRefusal.BUSY then
			p.attempts = p.attempts + 1
			p.reason = reason
			Agio.Log("info", "ah.auctions", "undercut.retry", "Parked undercut step refused again", {
				idx = p.idx, attempts = p.attempts, waitedSec = WaitedSeconds(p), outcome = "refused", reason = reason,
			})
			return
		end
		parked = nil
		Agio.Log("warn", "ah.auctions", "undercut.refused", "Undercut scan query refused; the scan stops", { idx = p.idx, reason = reason })
		StopScan(false)
		if Agio.Kit and type(Agio.Kit.ShowRefusal) == "function" then
			Agio.Kit.ShowRefusal(Agio.Enums.PurchaseRefusal.CALL_FAILED)
		end
	end

	scanBtn:SetScript("OnClick", function()
		if not Scan then
			return
		end
		-- Same button: while a scan runs, a click stops it.
		if scan and Scan.IsActive(scan) then
			CancelUndercut("scan_stopped")
			return
		end
		Render()
		local activeList = Owned and Owned.Filter(ownedList, "active") or ownedList
		if #activeList == 0 then
			Agio.Kit.Notify(AText("scan_no_auctions"), "warn")
			return
		end
		local queued = Scan.Build(scan, activeList)
		if queued == 0 then
			Agio.Kit.Notify(AText("scan_unreadable"), "warn")
			return
		end
		ClearSteps()
		loggedPass = 1
		scanBtn._label:SetText(AText("scan_stop"))
		Theme.SetButtonActive(scanBtn, true)
		Agio.Log("info", "ah.auctions", "undercut.scan", "Undercut scan started", { items = queued })
		Step()
	end)

	-- Item names come from Api.GetItemKeyInfo (ITEM_KEY_ITEM_INFO_RECEIVED) and the client item cache
	-- (GET_ITEM_INFO_RECEIVED): a burst of answers redraws the shown view once on the next frame. No request is sent.
	local itemInfoFlushScheduled = false
	local function ScheduleItemInfoRender()
		if not root:IsShown() or itemInfoFlushScheduled then
			return
		end
		itemInfoFlushScheduled = true
		local function Flush()
			itemInfoFlushScheduled = false
			if root:IsShown() then
				Render()
			end
		end
		if _G.C_Timer and type(_G.C_Timer.After) == "function" then
			_G.C_Timer.After(0, function()
				Agio.SafeCall("ah.auctions", "iteminfo.flush", Flush)
			end)
		else
			Flush()
		end
	end
	if Agio.Events and Agio.Events.RegisterWoWEvent then
		Agio.Events.RegisterWoWEvent("OWNED_AUCTIONS_UPDATED", function()
			if root:IsShown() then
				Render()
			end
		end)
		Agio.Events.RegisterWoWEvent("AUCTION_CANCELED", function()
			if root:IsShown() then
				RequestOwned("auction_canceled")
			end
		end)
		-- Someone bought one of the player's auctions: the server only sends a system message, so the owned list is
		-- requested again a moment later (the sale needs a beat to show on the server). A hidden view refreshes when shown.
		Agio.Events.RegisterWoWEvent("CHAT_MSG_SYSTEM", function(_, msg)
			if not (root:IsShown() and Agio.MODULES.OwnedAuctions.IsSoldMessage(msg)) then
				return
			end
			Agio.Log("info", "ah.auctions", "owned.sold_message", "An auction sold: refreshing the owned list")
			local function Refresh()
				if root:IsShown() then
					RequestOwned("sold_message")
				end
			end
			if _G.C_Timer and _G.C_Timer.After then
				_G.C_Timer.After(1, Refresh)
			else
				Refresh()
			end
		end)
		Agio.Events.RegisterWoWEvent("GET_ITEM_INFO_RECEIVED", ScheduleItemInfoRender)
		Agio.Events.RegisterWoWEvent("ITEM_KEY_ITEM_INFO_RECEIVED", ScheduleItemInfoRender)
		-- The answer to the item search in flight. A result of another item is ignored; the step's own answer is read
		-- once. A priced read moves the scan on at once; any other read fails the step (OnStepFailed).
		local function HandleScanResult(_, arg)
			local step = awaiting
			if not step or not root:IsShown() or not scan or not Scan then
				return
			end
			if not Scan.Answers(step.entry, arg) then
				Agio.Log("debug", "ah.auctions", "undercut.result.other", "Search result of another item ignored while the scan waits", {
					idx = step.idx, key = StepKey(step.entry), other = DescribeKey(arg),
				})
				return
			end
			local offers, commodity = Agio.AH.Query.GetSearchOffers(step.entry.itemKey, nil)
			CancelWatchdog(step)
			awaiting = nil
			local count = type(offers) == "table" and #offers or 0
			local priced = Scan.Record(scan, step.entry.itemKey, offers)
			local outcome = priced and "priced" or (count == 0 and "empty" or "unpriced")
			Agio.Log("debug", "ah.auctions", "undercut.step.read", "Undercut item read", {
				idx = step.idx, total = Scan.Total(scan), key = StepKey(step.entry), pass = step.pass,
				attempt = step.sendAttempt, commodity = commodity == true, offers = count, outcome = outcome,
			})
			if priced then
				-- The price is stored by the query's central recorder, from the event.
				Step()
				Render()
				return
			end
			OnStepFailed(step, outcome)
		end
		Agio.Events.RegisterWoWEvent("COMMODITY_SEARCH_RESULTS_UPDATED", HandleScanResult)
		Agio.Events.RegisterWoWEvent("ITEM_SEARCH_RESULTS_UPDATED", HandleScanResult)
	end

	if Agio.Events and Agio.Events.On then
		-- The client's message system is ready again: the parked undercut step is sent once more (no timer).
		Agio.Events.On("AH_THROTTLE_READY", function()
			Agio.SafeCall("ah.auctions", "undercut.retry", ResumeParked)
		end)
		-- The Auction House closed: the scan ends and a parked step is never sent when it opens again.
		Agio.Events.On("AH_CLOSED", function()
			CancelUndercut(Agio.Enums.PurchaseRefusal.AH_CLOSED)
		end)
	end

	-- The view is hidden (the tab was left or the frame closed): a parked step is dropped silently.
	root:SetScript("OnHide", function()
		CancelUndercut("view_hidden")
	end)

	---@return table|nil scan state (read-only use, for tests/inspection)
	function root:GetScan()
		return scan
	end

	function root:QuickRefresh()
		RequestOwned("quick_refresh")
	end

	-- Called by AHFrame when the player leaves this tab (tab_changed): the scan ends and its parked step is dropped.
	function root:CancelParkedQuery(reason)
		return CancelUndercut(reason)
	end

	function root:Refresh()
		RequestOwned("refresh")
		Render()
	end

	-- The zones the guided tour lights. `firstCancel` looks the Cancel button of the first active row up when a step
	-- shows (the rows are pooled), so no button is kept here.
	lastTourParts = {
		totals = subRow,
		filters = filterControl and filterControl.frame or nil,
		undercut = scanBtn,
		list = { hdr, listBox },
		empty = emptyState.frame,
		firstCancel = function()
			for i = 1, #rows do
				local row = rows[i]
				if row:IsShown() and row._cancel and row._cancel:IsShown() then
					return row._cancel
				end
			end
			return nil
		end,
	}

	return root
end
