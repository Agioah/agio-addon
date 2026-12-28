-- Configuration window: Tooltips page: the five canonical tooltip lines (visibility checks, order, live preview).
-- Built by ConfigWindow through ConfigPages.Tooltips.Create(ctx): `ctx` carries the window helpers (theme,
-- texts, the page builder, the control syncers); `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.Tooltips = Page

-- The meaning under each line's name (the prototype's .cfg-gm), by the line's key in ConfigSchema.TOOLTIP_LINES.
local LINE_DESC_KEYS = {
	typical = "cfg_tt_market_help",
	lowest = "cfg_tt_min_today_help",
	demand = "cfg_tt_demand_help",
	stock = "cfg_tt_stock_help",
	marketStock = "cfg_tt_market_stock_help",
	vendorSell = "cfg_tt_vendor_sell_help",
	disenchant = "cfg_tt_disenchant_help",
}
Page.LINE_DESC_KEYS = LINE_DESC_KEYS

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT, InstallHoverCell, InstallHoverSweep, RecomputeHover, Theme, tooltipSyncers = ctx.CT, ctx.InstallHoverCell, ctx.InstallHoverSweep, ctx.RecomputeHover, ctx.Theme, ctx.tooltipSyncers
	local FitButton, LayoutPage, MeasureText = ctx.FitButton, ctx.LayoutPage, ctx.MeasureText
	-- =========================================================================
	-- Tooltips Builder (5 canonical lines, check boxes, daily demand preview)
	-- =========================================================================
	local function SyncTooltipUI()
		for i = 1, #tooltipSyncers do
			tooltipSyncers[i]()
		end
	end

	local TOOLTIP_PREVIEW_DATA = {
		typical   = { left = function() return CT("cfg_tt_market") end,    right = function() return Agio.Money.Format(35) end },
		lowest    = { left = function() return CT("cfg_tt_min_today") end, right = function() return Agio.Money.Format(20) end },
		demand    = { left = function() return CT("cfg_tt_demand") end,    right = function() return Agio.PriceEngine.FormatDemandDaily(142) end },
		stock     = { left = function() return CT("cfg_tt_stock") end,     right = function() return CT("cfg_tt_stock_sample") end },
		marketStock = { left = function() return CT("cfg_tt_market_stock") end, right = function() return CT("cfg_tt_market_stock_sample") end },
		vendorSell = { left = function() return CT("cfg_tt_vendor_sell") end, right = function() return Agio.Money.Format(9) end },
		disenchant = { left = function() return CT("cfg_tt_disenchant") end, right = function() return Agio.Money.Format(1275) end },
	}

	local function GetTooltipCatalogSafe()
		if Agio.Config and type(Agio.Config.GetTooltipLineCatalog) == "function" then
			return Agio.Config.GetTooltipLineCatalog()
		end
		return {
			{ key = "typical",    labelKey = "cfg_tt_market",    cfgKey = "tooltipShowTypical",    default = true },
			{ key = "lowest", labelKey = "cfg_tt_min_today", cfgKey = "tooltipShowLowest", default = true },
			{ key = "demand",    labelKey = "cfg_tt_demand",    cfgKey = "tooltipShowDemand",    default = true },
			{ key = "stock",     labelKey = "cfg_tt_stock",     cfgKey = "tooltipShowStock",     default = true },
			{ key = "marketStock", labelKey = "cfg_tt_market_stock", cfgKey = "tooltipShowMarketStock", default = true },
			{ key = "vendorSell", labelKey = "cfg_tt_vendor_sell", cfgKey = "tooltipShowVendorSell", default = true },
			{ key = "disenchant", labelKey = "cfg_tt_disenchant", cfgKey = "tooltipShowDisenchant", default = true },
		}
	end

	local function GetTooltipOrderSafe()
		if Agio.Config and type(Agio.Config.GetTooltipLineOrder) == "function" then
			return Agio.Config.GetTooltipLineOrder()
		end
		local cat = GetTooltipCatalogSafe()
		local out = {}
		for i = 1, #cat do out[i] = cat[i].key end
		return out
	end

	local function GetTooltipDefByKey(key)
		local cat = GetTooltipCatalogSafe()
		for i = 1, #cat do
			if cat[i].key == key then return cat[i] end
		end
		return nil
	end

	-- The meaning of a line in the current language ("" for a line without one).
	local function TooltipMeaning(key)
		local descKey = LINE_DESC_KEYS[key]
		return descKey and CT(descKey) or ""
	end

	-- The preview (the prototype's .cfg-prev): a box with its heading and a sample tooltip (.cfg-tt) of the client's own look.
	local PREVIEW_PAD, PREVIEW_HEAD_H = 11, 16
	local TIP_W, TIP_PAD_X, TIP_PAD_Y = 314, 12, 10
	local TIP_LINE = 17.4
	local TIP_FILL, TIP_EDGE = { 0.035, 0.047, 0.078, 0.96 }, { 0.239, 0.275, 0.376, 1 }
	-- Where the preview's lines start (below the name, the type line and the separator).
	local PREVIEW_LINES_TOP = 61

	local function CreateTooltipPreviewBox(parentFrame)
		local wrap = CreateFrame("Frame", nil, parentFrame)
		wrap:SetHeight(175)
		wrap:SetPoint("TOPLEFT", parentFrame, "TOPLEFT", 0, 0)
		wrap:SetPoint("TOPRIGHT", parentFrame, "TOPRIGHT", 0, 0)
		Theme.Paint(wrap, "inset")

		local hdr = Theme.CreateText(wrap, "section", 10)
		hdr:SetPoint("TOPLEFT", PREVIEW_PAD, -PREVIEW_PAD - 1)
		hdr:SetText(CT("cfg_tt_preview_title"))

		local tipBox = CreateFrame("Frame", nil, wrap)
		tipBox:SetPoint("TOPLEFT", PREVIEW_PAD, -(PREVIEW_PAD + PREVIEW_HEAD_H))
		tipBox:SetSize(TIP_W, 148)
		-- The sample keeps the client tooltip's colours in every variation: a filled frame inside a 1 px edge.
		local edge = tipBox:CreateTexture(nil, "BACKGROUND", nil, 0)
		edge:SetAllPoints()
		Theme.Color(edge, "fill", TIP_EDGE[1], TIP_EDGE[2], TIP_EDGE[3], TIP_EDGE[4])
		local fill = tipBox:CreateTexture(nil, "BACKGROUND", nil, 1)
		fill:SetPoint("TOPLEFT", 1, -1)
		fill:SetPoint("BOTTOMRIGHT", -1, 1)
		Theme.Color(fill, "fill", TIP_FILL[1], TIP_FILL[2], TIP_FILL[3], 1)

		local itemTitle = Theme.CreateText(tipBox, "strong", 13)
		itemTitle:SetPoint("TOPLEFT", TIP_PAD_X, -TIP_PAD_Y - 2)
		itemTitle:SetText(CT("cfg_tt_sample_item"))

		-- The item's type line under the name (the prototype's sample: a trade good).
		local itemType = Theme.CreateText(tipBox, "small", "dim")
		itemType:SetPoint("TOPLEFT", TIP_PAD_X, -32)
		itemType:SetText(CT("cfg_tt_sample_type"))

		local sep = tipBox:CreateTexture(nil, "ARTWORK")
		sep:SetHeight(1)
		sep:SetPoint("TOPLEFT", TIP_PAD_X, -54)
		sep:SetPoint("TOPRIGHT", -TIP_PAD_X, -54)
		Theme.Color(sep, "fill", 1, 1, 1, 0.12)

		-- The empty state, in place of the lines when none is on (the prototype's "Sin líneas" text).
		local emptyTxt = Theme.CreateText(tipBox, "small", "dim")
		emptyTxt:SetPoint("TOPLEFT", TIP_PAD_X, -PREVIEW_LINES_TOP)
		emptyTxt:SetPoint("TOPRIGHT", -TIP_PAD_X, -PREVIEW_LINES_TOP)
		emptyTxt:SetJustifyH("LEFT")
		emptyTxt:SetWordWrap(true)
		emptyTxt:SetText(CT("cfg_tt_empty"))
		emptyTxt:Hide()

		local rowObjs = {}
		local catalog = GetTooltipCatalogSafe()
		for i = 1, #catalog do
			local r = CreateFrame("Frame", nil, tipBox)
			r:SetHeight(16)
			local lfs = Theme.CreateText(r, "small", "text")
			lfs:SetPoint("LEFT", 0, 0)
			local rfs = Theme.CreateText(r, "small", "text")
			rfs:SetPoint("RIGHT", 0, 0)
			rowObjs[i] = { frame = r, lfs = lfs, rfs = rfs }
		end

		local function SyncPreview()
			for i = 1, #rowObjs do rowObjs[i].frame:Hide() end
			emptyTxt:Hide()

			-- Lines stack one below the other at their measured height (GetStringHeight), so a larger text scale never
			-- overlaps them; the box and the wrap are sized to the lines. With no line on, the empty state takes their place.
			local cursorY = -PREVIEW_LINES_TOP
			local shownCount = 0
			local order = GetTooltipOrderSafe()
			for i = 1, #order do
				local key = order[i]
				local def = GetTooltipDefByKey(key)
				local spec = TOOLTIP_PREVIEW_DATA[key]
				if def and spec and Agio.Config.Get(def.cfgKey) == true then
					shownCount = shownCount + 1
					local ro = rowObjs[shownCount]
					if ro then
						ro.lfs:SetText(spec.left())
						ro.rfs:SetText(spec.right())
						local rowH = math.max(TIP_LINE, MeasureText(ro.lfs, "GetStringHeight", 14) + 2)
						ro.frame:SetHeight(rowH)
						ro.frame:ClearAllPoints()
						ro.frame:SetPoint("TOPLEFT", tipBox, "TOPLEFT", TIP_PAD_X, math.floor(cursorY + 0.5))
						ro.frame:SetPoint("TOPRIGHT", tipBox, "TOPRIGHT", -TIP_PAD_X, math.floor(cursorY + 0.5))
						ro.frame:Show()
						cursorY = cursorY - rowH
					end
				end
			end
			if shownCount == 0 then
				emptyTxt:SetHeight(math.max(14, MeasureText(emptyTxt, "GetStringHeight", 14)))
				emptyTxt:Show()
				cursorY = cursorY - emptyTxt:GetHeight() - 1
			end
			local boxH = math.max(76, math.ceil(math.abs(cursorY)) + TIP_PAD_Y)
			tipBox:SetHeight(boxH)
			wrap:SetHeight(boxH + 2 * PREVIEW_PAD + PREVIEW_HEAD_H)
			Agio.Log("info", "tooltips", "tooltip.preview.render", "Tooltip preview rendered", { lines = shownCount })
		end

		tooltipSyncers[#tooltipSyncers + 1] = SyncPreview
		SyncPreview()
		-- The lines are measured in the text scale, so the preview renders again when the scale changes.
		if Agio.Theme and Agio.Theme.OnFontsChanged then
			Agio.Theme.OnFontsChanged(function()
				SyncPreview()
				Agio.Log("info", "tooltips", "tooltip.font.applied", "Tooltip preview re-laid out after a text scale change", {
					offset = Agio.Config.Get("uiFontOffset"),
				})
			end)
		end
		return wrap
	end

	-- A line of the list (the prototype's .cfg-gr): the grip, the check, the name, its position and the arrows.
	local PAD = 15 -- the card's padding and its edge
	local GRIP_MID, GRIP_SIZE = 24, 14
	local CHECK_X, NAME_X = 39, 61
	local ARROW, LINE_GAP = 28, 6
	local LINE_MIN_H = ARROW + 1 -- the arrows and the rule under the line
	local POS_W = 24 -- the position number ("#6") before the arrows
	local NAME_RIGHT = PAD + 2 * ARROW + 3 * LINE_GAP + POS_W -- what a name leaves free on its right
	local LIST_FALLBACK_W = 620 -- the list's width before the client has laid it out (the page's width)

	-- The lines list (as in 0.11.0): one row per position of the order, with its check, the line's name and its position.
	-- Press a row and drag it over another position: the line drops where the insertion line shows (Agio.Config.MoveTooltipLine).
	-- The up and down icons of a row move the line one position up or down.
	local function BuildLinesList(parent)
		local numLines = #GetTooltipCatalogSafe()
		local rowHeight = math.max(Theme.Num("rowh"), LINE_MIN_H)
		local Columns = Agio.UI.ConfigColumns -- the shared measure and placement of a row's name over its meaning

		local listBox = CreateFrame("Frame", nil, parent)
		listBox:SetPoint("TOPLEFT", 0, 0)
		listBox:SetPoint("TOPRIGHT", 0, 0)
		listBox:SetClipsChildren(true)

		local insertLine = listBox:CreateTexture(nil, "OVERLAY", nil, 5)
		insertLine:SetHeight(2)
		insertLine:Hide()

		-- The drag of the list, in line positions. Created below, once the paint, move and settle functions exist.
		local drag
		local highlight -- the dragged or flashed line, by its key (ConfigColumns.NewHighlight), created with the drag
		local rows = {}

		-- A line's look, the only writer of it: the highlight of its key (the lift) while it is dragged or just moved, the row
		-- hover otherwise and never during a drag. The same look as the columns block (ConfigColumns.PaintLine).
		local function PaintRow(row)
			local key = row._lineKey
			local mode = (key ~= nil and key == highlight.Key()) and highlight.Mode() or nil
			Columns.PaintLine(row, mode, drag.Active())
		end

		local function SyncList()
			local order = GetTooltipOrderSafe()
			for i = 1, #rows do
				local row = rows[i]
				local key = order[i]
				local def = key and GetTooltipDefByKey(key) or nil
				if def then
					row._orderIdx = i
					row._cfgKey = def.cfgKey
					row._lineKey = key
					row._hasMeaning = LINE_DESC_KEYS[key] ~= nil
					row._labelRender = function() return CT(def.labelKey) end
					Agio.Theme.Text.Fit(row._lbl, row._labelRender, row._nameW or LIST_FALLBACK_W - NAME_RIGHT - NAME_X)
					Agio.Theme.Text.SetComposed(row._desc, function() return TooltipMeaning(row._lineKey) end)
					local on = Agio.Config.Get(def.cfgKey) == true
					row._chk:SetChecked(on)
					row._posLbl:SetText("#" .. tostring(i))
					PaintRow(row)
					Theme.Text.Apply(row._lbl, "body", on and "text" or "muted")
					row:Show()
				else
					row:Hide()
				end
			end
		end

		-- The drop line sits between two lines: below the target when the drag moves down, above it when it moves up.
		local function DrawDropLine()
			local acc = Theme.Token("acc")
			local idx = drag.Target()
			Agio.Theme.Color(insertLine, "line", acc[1], acc[2], acc[3], 0.95)
			insertLine:ClearAllPoints()
			local lineY = -((idx > drag.From()) and idx or (idx - 1)) * rowHeight
			insertLine:SetPoint("TOPLEFT", listBox, "TOPLEFT", PAD, lineY)
			insertLine:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", -PAD, lineY)
			insertLine:Show()
		end

		drag = Agio.UI.ConfigColumns.NewReorder({
			paint = function(phase)
				if phase == "track" then
					DrawDropLine()
					return
				end
				if phase == "begin" then
					-- The press highlights the dragged line by its key (the highlight repaints the lines).
					local row = rows[drag.From()]
					highlight.Begin(row and row._lineKey or nil)
				elseif phase == "end" then
					insertLine:Hide()
					highlight.Clear()
				end
				SyncList()
			end,
			move = function(src, dst)
				if Agio.Config.MoveTooltipLine then Agio.Config.MoveTooltipLine(src, dst) end
			end,
			settle = function()
				SyncTooltipUI()
				RecomputeHover(rows, #rows, PaintRow)
			end,
		})
		highlight = Columns.NewHighlight(function()
			for i = 1, #rows do PaintRow(rows[i]) end
		end)
		-- A drag and a flash end at a look change or a language change, as in the columns block.
		Columns.OnLookChange(function()
			drag.Finish(false)
			highlight.Clear()
		end)
		listBox:SetScript("OnHide", function()
			drag.Finish(false)
			highlight.Clear()
		end)

		-- The line under the cursor: the row at the cursor, clamped to the list. nil when the client cannot tell.
		local function LocateListDrag()
			local scale = listBox:GetEffectiveScale()
			local topY = listBox:GetTop()
			if not scale or scale <= 0 or not topY then return nil end
			local cursorY = select(2, _G.GetCursorPosition()) / scale
			local idx = math.max(1, math.min(numLines, math.floor((topY - cursorY) / rowHeight) + 1))
			return idx, idx ~= drag.From()
		end

		-- The drag poll of the list, only active while dragging; the hover safety net of the rows is installed on top of it below.
		local function PollListDrag()
			drag.Poll(LocateListDrag)
		end

		for i = 1, numLines do
			---@class AgioConfigTooltipRow: Button
			---@field _orderIdx integer the line's position in the tooltip order
			---@field _cfgKey string|nil the preference the row's check writes
			---@field _bg Texture
			---@field _handle Texture the drag icon (grip)
			---@field _chk AgioThemeCheck|nil the line's check box
			---@field _lbl FontString the line's name
			---@field _desc FontString the line's meaning, under its name
			---@field _hasMeaning boolean the line has a meaning to show
			---@field _lineKey string|nil the line's key in the tooltip order
			---@field _labelRender fun(): string|nil the name in the current language, cut to _nameW
			---@field _nameW number|nil the width the name and the meaning wrap in
			---@field _dnBtn Button
			---@field _upBtn Button
			---@field _posLbl FontString the position number
			local row = CreateFrame("Button", nil, listBox)
			row._orderIdx = i

			-- The row hover and the lift of a highlighted line (the same textures as the columns block).
			Columns.NewLineLook(row)
			local rule = row:CreateTexture(nil, "ARTWORK")
			rule:SetHeight(1)
			rule:SetPoint("BOTTOMLEFT", PAD, 0)
			rule:SetPoint("BOTTOMRIGHT", -PAD, 0)
			Agio.Theme.Color(rule, "rule", 1, 1, 1, 0.06)

			-- The grip: the drag icon alone (the drag itself starts on the row).
			row._handle = row:CreateTexture(nil, "ARTWORK")
			row._handle:SetSize(GRIP_SIZE, GRIP_SIZE)
			row._handle:SetPoint("CENTER", row, "LEFT", GRIP_MID, 0)
			Agio.Theme.Icons.Bind(row._handle, "drag", "muted")

			row._chk = Theme.Choice.CreateCheck(row, {
				checked = true,
				onChange = function(checked)
					if row._cfgKey then
						Agio.Config.Set(row._cfgKey, checked)
						SyncTooltipUI()
					end
				end,
			})
			row._chk:SetPoint("LEFT", CHECK_X, 0)

			row._lbl = Theme.CreateText(row, "body", "text")
			row._lbl:SetWordWrap(false)
			-- The meaning under the name (the prototype's .cfg-gm): it wraps in the width of the name.
			row._desc = Theme.CreateText(row, "small", "muted")
			row._desc:SetJustifyH("LEFT")
			row._desc:SetWordWrap(true)

			local function MoveBy(delta)
				local to = (row._orderIdx or 0) + delta
				if to >= 1 and to <= numLines and Agio.Config.MoveTooltipLine then
					local key = row._lineKey
					Agio.Config.MoveTooltipLine(row._orderIdx, to)
					SyncTooltipUI()
					-- The moved line flashes at its new place, found by its key.
					highlight.Flash(key)
				end
			end
			row._dnBtn = Theme.Button.CreateIcon(row, "down", { size = ARROW, onClick = function() MoveBy(1) end })
			row._dnBtn:SetPoint("RIGHT", -PAD, 0)
			row._upBtn = Theme.Button.CreateIcon(row, "up", { size = ARROW, onClick = function() MoveBy(-1) end })
			row._upBtn:SetPoint("RIGHT", row._dnBtn, "LEFT", -LINE_GAP, 0)

			row._posLbl = Theme.CreateText(row, "body", "muted")
			row._posLbl:SetPoint("RIGHT", row._upBtn, "LEFT", -LINE_GAP, Theme.Text.MiddleY("body"))

			row:SetScript("OnMouseDown", function(_, btn)
				if btn ~= "LeftButton" then return end
				drag.Begin(row._orderIdx, nil)
			end)
			row:SetScript("OnMouseUp", function(_, btn)
				if btn == "LeftButton" and drag.Active() then drag.Finish(true) end
			end)
			InstallHoverCell(row, PaintRow)
			rows[i] = row
		end
		InstallHoverSweep(listBox, rows, PaintRow, PollListDrag)

		-- Every row takes the tallest content (its name over its meaning, measured at the current text size) or the skin's row
		-- height, whichever is taller, so all rows share one height and the drag keeps its positions. A name is cut to the width
		-- left by the grip, the check and the arrows, and its meaning wraps in that same width. A variation change re-stacks them.
		-- Returns the height of the list.
		local function LayoutRows()
			local listW = listBox:GetWidth() or 0
			if listW <= 0 then listW = LIST_FALLBACK_W end
			local nameW = math.max(40, listW - NAME_X - NAME_RIGHT)
			rowHeight = math.max(Theme.Num("rowh"), LINE_MIN_H)
			local contentH, nameH = {}, {}
			for i = 1, numLines do
				local row = rows[i]
				row._nameW = nameW
				if row._labelRender then Agio.Theme.Text.Fit(row._lbl, row._labelRender, nameW) end
				row._desc:SetWidth(nameW)
				contentH[i], nameH[i] = Columns.MeasureRowText(row._lbl, row._desc, row._hasMeaning == true)
				rowHeight = math.max(rowHeight, contentH[i] + 2 * Columns.ROW_PAD)
			end
			for i = 1, numLines do
				local row = rows[i]
				row:ClearAllPoints()
				row:SetHeight(rowHeight)
				row:SetPoint("TOPLEFT", listBox, "TOPLEFT", 0, -(i - 1) * rowHeight)
				row:SetPoint("TOPRIGHT", listBox, "TOPRIGHT", 0, -(i - 1) * rowHeight)
				Columns.PlaceRowText(row, row._lbl, row._desc, row._hasMeaning == true, NAME_X, rowHeight, contentH[i], nameH[i])
			end
			listBox:SetHeight(numLines * rowHeight)
			return numLines * rowHeight
		end

		LayoutRows()
		tooltipSyncers[#tooltipSyncers + 1] = SyncList
		SyncList()
		return LayoutRows
	end

	-- The lines list above and the preview below, stacked as one block at the page's width: the list first, then the
	-- preview of it. The block is as tall as the two together (re-fitted on every change and font change).
	local STACK_GAP, PREVIEW_BOTTOM = 12, 4
	local function BuildLinesAndPreview(page, api)
		local container = CreateFrame("Frame", nil, page)
		local listCol = CreateFrame("Frame", nil, container)
		local previewCol = CreateFrame("Frame", nil, container)
		local LayoutRows = BuildLinesList(listCol)
		local listBlockH = LayoutRows()
		local wrap = CreateTooltipPreviewBox(previewCol)
		local entry = api.Track(container, listBlockH)

		-- Both parts get an explicit size from the block's width (never a width that depends on the other part), so the
		-- preview always has a valid rect, even before the block is anchored on the page.
		local function LayoutColumns()
			local cw = container:GetWidth() or 0
			local w = math.max(340, cw > 0 and cw or 620)
			listCol:ClearAllPoints()
			listCol:SetPoint("TOPLEFT", container, "TOPLEFT", 0, 0)
			listCol:SetSize(w, listBlockH)
			previewCol:ClearAllPoints()
			previewCol:SetPoint("TOPLEFT", container, "TOPLEFT", PAD, -(listBlockH + STACK_GAP))
			previewCol:SetSize(w - 2 * PAD, math.max(1, wrap:GetHeight() or 1))
		end

		-- The block is fitted to its width and its content: the list takes the width first (so its names and meanings wrap in
		-- it), then the rows take their height, then the preview sits under them. A resize of the page fits it again.
		local fitting = false
		local function FitBlock()
			if fitting then return end
			fitting = true
			LayoutColumns()
			listBlockH = LayoutRows()
			LayoutColumns()
			local h = listBlockH + STACK_GAP + (wrap:GetHeight() or 0)
			container:SetHeight(h)
			entry.h = h + PREVIEW_BOTTOM
			LayoutPage(api.LayoutKey)
			fitting = false
		end

		container:SetScript("OnSizeChanged", function()
			Agio.Theme.Window.Resized(container, "config.tooltips.fit", FitBlock)
		end)
		container:SetScript("OnShow", function()
			LayoutColumns()
		end)
		LayoutColumns()
		tooltipSyncers[#tooltipSyncers + 1] = FitBlock
		FitBlock()
		if Agio.Theme and Agio.Theme.OnFontsChanged then Agio.Theme.OnFontsChanged(FitBlock) end
	end

	local pages = {}

	pages["tooltips"] = function(b, page, tracked)

		b.Section(CT("cfg_sec_tt_lines"), nil, "cfg_sec_tt_lines")
		b.Note(CT("cfg_tt_lines_help"))

		-- The order and the visibility of the lines are stored once each (tooltipLineOrder and the six show keys).
		local showKeys = { "tooltipLineOrder" }
		for i = 1, #Agio.ConfigSchema.TOOLTIP_LINES do
			showKeys[#showKeys + 1] = Agio.ConfigSchema.TOOLTIP_LINES[i].cfgKey
		end
		b.Section(CT("cfg_tt_lines_title"), nil, "cfg_tt_lines_title")
		b.Custom(function(api) BuildLinesAndPreview(page, api) end, CT("cfg_tt_lines_title"), showKeys,
			{ hint = CT("cfg_tt_lines_help"), kw = "cfg_kw_tooltip" })

		b.Action(CT("cfg_tt_reset_label"), {
			{ label = CT("cfg_reset"), fn = function()
				if Agio.Config.ResetTooltipLines then Agio.Config.ResetTooltipLines() end
				SyncTooltipUI()
				Agio.Kit.Notify(CT("cfg_tt_reset_msg"), "success")
			end },
		}, { hint = CT("cfg_tt_reset_help") })
	end

	-- The preview and the line rows take the accent at each paint: a palette change repaints them at once.
	Theme.OnChange(SyncTooltipUI)

	return { pages = pages, SyncTooltipUI = SyncTooltipUI }
end

return Page
