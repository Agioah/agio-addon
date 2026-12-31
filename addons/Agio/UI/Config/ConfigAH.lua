-- Configuration window: the Auction House page ("ah"), one column of sections: Comprar (the purchase preferences and the
-- layout reset), Vender (the sell duration), Columnas (the offer columns grid) and Listas prehechas (loads the lists Agio
-- delivers).
-- The Sniper's settings are not here: its window sets them (AGENTS.md, the Sniper exception).
-- Built by ConfigWindow through ConfigPages.AH.Create(ctx): `ctx` carries the window helpers (theme,
-- texts, the page builder, the control syncers); `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

local Page = {}
Agio.UI.ConfigPages.AH = Page

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT, InstallHoverCell, InstallHoverSweep, RecomputeHover, Theme, configControlSyncers, offerColSyncers = ctx.CT, ctx.InstallHoverCell, ctx.InstallHoverSweep, ctx.RecomputeHover, ctx.Theme, ctx.configControlSyncers, ctx.offerColSyncers
	local FitButton, ManageButtonRow = ctx.FitButton, ctx.ManageButtonRow
	local ConfigColumns = Agio.UI.ConfigColumns
	local function EmitOfferColsChanged(...)
		if not (Agio.Events and Agio.Events.Emit) then return end
		local ev = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.OFFER_COLUMNS_CHANGED) or "OFFER_COLUMNS_CHANGED"
		Agio.Events.Emit(ev, ...)
	end

	-- The offer columns are the Agio_AH module's (Agio.MODULES.OfferColumns): with the module off there are none to show, so
	-- the readers answer empty and the Columns section is not built (see ColumnsSection).
	local function GetOfferColCatalog()
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		return (oc and type(oc.GetCatalog) == "function") and oc.GetCatalog() or {}
	end

	local function GetOfferColOrder()
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.GetOrder) == "function" then return oc.GetOrder() end
		return {}
	end

	local function IsOfferColEnabled(colKey)
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.IsEnabled) == "function" then return oc.IsEnabled(colKey) end
		return false
	end

	local function ToggleOfferCol(colKey)
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.Toggle) == "function" then return oc.Toggle(colKey) end
		return false
	end

	local function MoveOfferCol(fromIdx, toIdx)
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.MoveColumn) == "function" then return oc.MoveColumn(fromIdx, toIdx) end
		return false
	end

	local function GetOfferColAlign(colKey)
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.AlignOf) == "function" then return oc.AlignOf(colKey) end
		return "r"
	end

	local function SetOfferColAlign(colKey, align)
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.SetAlign) == "function" then return oc.SetAlign(colKey, align) end
		return false
	end

	local function ResetAHLayoutOnly()
		if not Agio.db then Agio.Config.Init() end
		Agio.Config.SaveLayout("ah_buy", { splitRatio = 0.40 })
		rawset(Agio.db, "buyNavSplitRatio", nil)
		Agio.Config.SaveLayout("ah", { col1Ratio = false, col3Ratio = false, browseCol1Ratio = false })
		if Agio.Events and Agio.Events.Emit then
			Agio.Events.Emit((Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.AH_LAYOUT_RESET) or "AH_LAYOUT_RESET")
		end
		Agio.Kit.Notify(CT("cfg_ah_layout_reset"), "success")
	end

	-- Resets the offer columns, their order and the Buy split ratio to their defaults (the module's ResetDefaults, which emits the
	-- grid and layout events). It shows no toast: the grid's own reset button and the page reset each tell the player their own way.
	local function ResetOfferGridDefaults()
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.ResetDefaults) == "function" then oc.ResetDefaults() end
	end

	local function ResetOfferColsAndSplit()
		ResetOfferGridDefaults()
		Agio.Kit.Notify(CT("cfg_cols_reset"), "success")
	end

	local function ComputeOfferColLayout(totalW, rightReserve)
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.ComputeLayout) == "function" then return oc.ComputeLayout(totalW, rightReserve) end
		return {}
	end

	local PREVIEW_SAMPLES = {
		{ offer = { price = 41000, qty = 12, ownerCount = 3, isMine = false }, marketPrice = 50000, histPrice = 48000, vendorSell = 12500, cumQty = 12, targetPrice = 50000, flipMark = { role = "profit", unitProfit = 6500 } },
		{ offer = { price = 50000, qty = 20, ownerCount = 5, isMine = true  }, marketPrice = 50000, histPrice = 48000, vendorSell = 12500, cumQty = 32, targetPrice = 50000, flipMark = { role = "target", unitProfit = 0 } },
		{ offer = { price = 58000, qty = 8,  ownerCount = 2, isMine = false }, marketPrice = 50000, histPrice = 48000, vendorSell = 12500, cumQty = 40, targetPrice = 50000, flipMark = nil },
	}

	local function FormatOfferPreviewCell(colKey, ctx)
		local oc = Agio.MODULES and Agio.MODULES.OfferColumns
		if oc and type(oc.FormatCell) == "function" then return oc.FormatCell(colKey, ctx) end
		return "—"
	end

	-- The offer grid's columns, through the shared block (UI/Config/ConfigColumns.lua): the adapter of the OfferColumns
	-- module, which keeps its own saved keys (offerColumns, offerColumnOrder). Its header is the module's own layout.
	local OFFER_SPEC = {
		catalog = GetOfferColCatalog,
		labelOf = function(labelKey) return CT(labelKey) end,
		label = CT("cfg_cols_label_offers"),
		isEnabled = IsOfferColEnabled,
		toggle = ToggleOfferCol,
		order = GetOfferColOrder,
		move = MoveOfferCol,
		alignOf = GetOfferColAlign,
		setAlign = SetOfferColAlign,
		reset = ResetOfferColsAndSplit,
		layout = ComputeOfferColLayout,
		samples = PREVIEW_SAMPLES,
		formatPreview = FormatOfferPreviewCell,
		trailingLabel = CT("cfg_buy_btn"),
		syncers = offerColSyncers,
	}
	-- The block's height is the track's height of its row; a font change re-stacks the page ("ah").
	local function CreateOfferColumnsGrid(page, api)
		local entry
		local spec = {}
		for k, v in pairs(OFFER_SPEC) do spec[k] = v end
		spec.live = api.Filter == nil
		spec.onHeight = function(h)
			if entry then
				entry.h = h
				ctx.LayoutPage("ah")
			end
		end
		local container, h = ConfigColumns.Create(ctx, page, spec)
		entry = api.Track(container, h)
	end


	-- =========================================================================
	-- Auction House page: the purchase, sell and favourites preferences, the offer grid and the layout resets.
	-- =========================================================================
	local function PurchaseModeValue()
		return Agio.Config.Get("ahGoblinMode") == true and "goblin" or "ask"
	end

	local function SetPurchaseMode(v)
		-- Exclusive pair (Core/ConfigSchema.lua): turning one on turns the other off.
		if v == "goblin" then
			Agio.Config.Set("ahGoblinMode", true)
		else
			Agio.Config.Set("ahAskMode", true)
		end
	end

	local pages = {}

	-- The Auction House page is one column of sections: Comprar (the purchase confirmation, the safe-buy ceiling, the refresh key
	-- and the layout reset), Vender (the default duration), Columnas (the offer grid) and Listas prehechas (the ready-made lists);
	-- the last two are built only while Agio_AH runs.
	local function BuySection(b)
		b.Section(CT("cfg_sec_ah_buy"), nil, "cfg_sec_ah_buy")
		b.Seg(CT("cfg_ah_confirm"), { "ahAskMode", "ahGoblinMode" },
			{
				{ value = "ask", label = CT("cfg_ah_confirm_ask") },
				{ value = "goblin", label = CT("cfg_ah_confirm_goblin") },
			},
			PurchaseModeValue, SetPurchaseMode,
			{ hintFn = function()
				return PurchaseModeValue() == "goblin" and CT("cfg_ah_confirm_goblin_hint") or CT("cfg_ah_confirm_ask_hint")
			end, kw = "cfg_kw_confirm" })
		b.Stepper(CT("cfg_safe_buy_max"), "safeBuyMaxPctMarket", 50, 300, 5,
			function(v) return tostring(v) .. " %" end,
			function() return tonumber(Agio.Config.Get("safeBuyMaxPctMarket")) or 120 end,
			function(v) Agio.Config.Set("safeBuyMaxPctMarket", v) end, { hint = CT("cfg_safe_buy_help"), kw = "cfg_kw_safe" })
		b.Toggle(CT("cfg_refresh_hotkey"), "ahRefreshHotkey",
			function() return Agio.Config.Get("ahRefreshHotkey") == true end,
			function(v) Agio.Config.Set("ahRefreshHotkey", v) end, { hint = CT("cfg_refresh_help"), kw = "cfg_kw_hotkey" })

		b.Section(CT("cfg_sec_ah_restore"), nil, "cfg_sec_ah_restore")
		b.Action(CT("cfg_ah_layout_label"), {
			{ label = CT("cfg_reset"), fn = ResetAHLayoutOnly },
		}, { hint = CT("cfg_ah_layout_help") })
	end

	local function SellSection(b)
		b.Section(CT("cfg_sec_ah_sell"), nil, "cfg_sec_ah_sell")
		b.Seg(CT("cfg_default_sell_duration"), "defaultSellDuration",
			{
				{ value = 2, label = CT("cfg_duration_hours", 2) },
				{ value = 8, label = CT("cfg_duration_hours", 8) },
				{ value = 24, label = CT("cfg_duration_hours", 24) },
			},
			function() return Agio.Config.Get("defaultSellDuration") end,
			function(v) Agio.Config.Set("defaultSellDuration", v) end, { hint = CT("cfg_sell_duration_help"), kw = "cfg_kw_duration" })
	end

	-- Built only while Agio_AH runs: its OfferColumns module is the one source of the columns (no copy here). The page reset and
	-- Reset every setting also reset the grid (its columns, order and Buy split are not schema fields): the page hook is
	-- registered here, next to the grid it resets.
	local function ColumnsSection(b, page)
		if not Agio.Modules.Has("ah") then return end
		b.PageReset(ResetOfferGridDefaults)
		b.Section(CT("cfg_sec_columns"), true, "cfg_sec_columns")
		b.Custom(function(api)
			CreateOfferColumnsGrid(page, api)
		end, CT("cfg_cols_label_offers"), nil, { kw = "cfg_kw_columns" })
	end

	-- =========================================================================
	-- Ready-made lists (#260): the body of the lists step of the Welcome (UI/ListCards.lua) and one button that loads the ticked
	-- lists. They act on the player's shopping lists, they are not preferences: they apply at once, so they are outside Save and
	-- Cancel, and no reset hook (PageReset) is registered: a reset of the page or of every setting never touches them.
	-- =========================================================================
	local Prebuilt = Agio.PrebuiltLists
	local ListCards = Agio.UI.ListCards
	local LIST_FOOT_GAP = 10    -- between the columns and the line under them
	local LIST_FOOT_X = 2       -- that line starts where the section's title does
	local LIST_BUTTON_GAP = 16  -- between the help text and the button
	local LIST_BASE_GAP = 14    -- Welcome's reference --gap
	local LIST_NOTE_GAP = 28    -- Welcome's NOTE_TEXT_GAP (between the cards and the agioah.com line)
	local LIST_NOTE_LINE_H = 15.4 -- one line of the 11 px dim note (1.4)

	-- The ticked lists, by key: one set for the page and the search results. It lasts while the page is open.
	local tickedLists = {}
	-- Redraws the ticks of the block of each page (the page itself, or the search results). A rebuilt page replaces its own.
	local listSyncs = {}
	-- One reusable block per layout key so repeated search rebuilds re-parent the same frames instead of leaking new ones.
	local listBlocks = {}

	local function SyncLists()
		for _, sync in pairs(listSyncs) do sync() end
	end

	local function ClearTicks()
		for key in pairs(tickedLists) do tickedLists[key] = nil end
		SyncLists()
	end

	-- Loads the ticked lists: a missing one is imported, one that is there goes back to its original items. A list that would
	-- lose changes and is not in `named` (it changed or came back while the question was open) is left as it is: the player was
	-- not told of its loss. An untouched list counts as loaded.
	-- A confirmed reset clears the session undo stack (so no earlier undo restores the old list); an import-only load keeps
	-- the stack and preserves each imported list across older undo snapshots.
	local function LoadLists(keys, named)
		local missing, missingBefore, didReset, loaded = {}, {}, false, 0
		for _, key in ipairs(keys) do
			if not Prebuilt.FindList(Agio.db, key) then
				missing[#missing + 1] = key
				if not Prebuilt.IsPresent(Agio.db, key) then
					missingBefore[key] = true
				end
			elseif named[key] and Prebuilt.Reset(Agio.db, key) then
				didReset = true
				loaded = loaded + 1
			elseif not Prebuilt.WouldLoseChanges(Agio.db, key) and Prebuilt.Reset(Agio.db, key) then
				loaded = loaded + 1
			end
		end
		loaded = loaded + Prebuilt.Import(Agio.db, missing)
		local transfer = Agio.MODULES and Agio.MODULES.BuyListsTransfer
		if transfer then
			if didReset and type(transfer.ClearUndo) == "function" then
				transfer.ClearUndo()
				if Agio.Log then
					Agio.Log("info", "config", "lists.undo_cleared", "Cleared shopping list undo stack after confirmed ready-made list reset", {})
				end
			elseif not didReset and type(transfer.PreserveInUndo) == "function" then
				local importedIds = {}
				for _, key in ipairs(missing) do
					if missingBefore[key] and Prebuilt.FindList(Agio.db, key) then
						importedIds[#importedIds + 1] = Prebuilt.PRESET_PREFIX .. key
					end
				end
				if #importedIds > 0 then
					transfer.PreserveInUndo(importedIds)
				end
			end
		end
		ClearTicks()
		if Agio.Events and Agio.Events.Emit then Agio.Events.Emit("AH_LISTS_CHANGED") end
		Agio.Kit.Notify(CT("cfg_lists_loaded", loaded), "success")
	end

	-- The button: only the lists that would lose the player's changes are named in one question before anything is loaded.
	local function LoadTicked()
		local keys, named, names = {}, {}, {}
		for _, preset in ipairs(Prebuilt.Catalog()) do
			if tickedLists[preset.key] then
				keys[#keys + 1] = preset.key
				local list = Prebuilt.FindList(Agio.db, preset.key)
				if list and Prebuilt.WouldLoseChanges(Agio.db, preset.key) then
					named[preset.key] = true
					-- The name the shopping lists window shows: the player may have renamed the list.
					names[#names + 1] = Agio.MODULES.BuyLists.LabelOf(list)
				end
			end
		end
		if #keys == 0 then return end
		if #names == 0 then
			LoadLists(keys, named)
			return
		end
		ctx.Confirm(CT("cfg_lists_reset_title"), CT("cfg_lists_reset_msg", table.concat(names, ", ")), CT("cfg_lists_load"), function()
			LoadLists(keys, named)
		end)
	end

	---@class AgioReadyListHandle: Frame
	---@field _readyLists string|nil

	---@class AgioReadyListsEntry
	---@field h number
	---@field y number|nil

	---@class AgioReadyListsBlock
	---@field block Frame
	---@field entry AgioReadyListsEntry|nil
	---@field sync (fun())|nil
	---@field layout (fun())|nil
	---@field moving boolean|nil true while a redraw re-parents the block: that is not an opening

	-- The section's block: the Welcome step 7 body (cards + agioah.com line on the left, scrollable "Que trae (N)" panel on the
	-- right at the left column's height, stacked when narrow) and under them the help text and the button.
	local function CreateListsBlock(page, api)
		local key = api.LayoutKey
		local cached = listBlocks[key] ---@type AgioReadyListsBlock|nil
		if cached then
			cached.moving = true
			cached.block:SetParent(page)
			cached.block:Show()
			cached.moving = false
			cached.entry = api.Track(cached.block, cached.entry and cached.entry.h or 1)
			if cached.sync then cached.sync() end
			ctx.LayoutPage(key)
			if cached.layout then cached.layout() end
			return
		end

		local Cards = Theme.Cards
		local catalog = Prebuilt.Catalog()
		local block = _G.CreateFrame("Frame", nil, page)
		---@type AgioReadyListsBlock
		cached = { block = block, entry = nil, sync = nil, layout = nil }
		listBlocks[key] = cached

		local itemsPanel = ListCards.CreateItemsPanel(block, {
			initialKey = catalog[1] and catalog[1].key or nil,
			chainWheel = true,
			isInView = ctx.IsEntryInView and function()
				return ctx.IsEntryInView(cached.entry, key)
			end or nil,
		})
		local cards = ListCards.Create(block, {
			isPicked = function(presetKey) return tickedLists[presetKey] == true end,
			onPick = function(preset)
				tickedLists[preset.key] = not tickedLists[preset.key] or nil
				itemsPanel:SetFocus(preset.key)
				SyncLists()
			end,
			counter = true,
		})
		local badges = {}
		for _, item in ipairs(cards.singles) do
			if item.preset.recommended then
				local badge = ListCards.AddBadge(item.card, Agio.Strings.T("welcome", "s_lists_badge"))
				item.card.badge = badge
				badges[#badges + 1] = badge
			end
		end
		local more = ListCards.SHOW_MORE_LISTS_LINK and Cards.Label(block, "dim", 11, Agio.Strings.T("welcome", "s_lists_more")) or nil
		local help = Cards.Label(block, "small", "muted", CT("cfg_lists_help"))
		local button = ctx.SmallButton(block, CT("cfg_lists_load"), LoadTicked)
		-- The QA scenes and the tests find the controls by these marks: a label is not unique in the window.
		local buttonMark = button --[[@as AgioReadyListHandle]]
		buttonMark._readyLists = "load"
		local panelMark = itemsPanel.panel --[[@as AgioReadyListHandle]]
		panelMark._readyLists = "items"
		for _, item in ipairs(cards.singles) do
			local cardMark = item.card --[[@as AgioReadyListHandle]]
			cardMark._readyLists = item.preset.key
		end
		for _, role in ipairs(cards.roles) do
			local chipMark = role.chip --[[@as AgioReadyListHandle]]
			chipMark._readyLists = role.preset.key
		end

		cached.entry = api.Track(block, 1)
		local laidW = nil
		local function Layout()
			local w = block:GetWidth() or 0
			if w <= 0 then return end
			laidW = w
			local gap = Theme.Num("gap")
			local gapShift = gap - LIST_BASE_GAP
			local leftW, rightW = ListCards.SplitWidths(w, gap)
			local stacked = leftW < ListCards.MIN_LEFT_W or rightW < ListCards.MIN_RIGHT_W
			if stacked then
				leftW, rightW = w, w
			end

			local cy = 0
			local cardGap = ListCards.ROW_GAP
			for i = 1, #badges do
				ListCards.SizeBadge(badges[i])
			end
			for _, item in ipairs(cards.singles) do
				Cards.Slot(item.card, block, 0, cy)
				cy = cy + cards:PlaceSingle(item, leftW) + cardGap
			end
			if cards.dungeon then
				Cards.Slot(cards.dungeon, block, 0, cy)
				cy = cy + cards:PlaceDungeon(leftW) + cardGap
			end
			local leftH = math.ceil(cy - cardGap)
			if more then
				local moreY = cy - cardGap + LIST_NOTE_GAP + gapShift
				Cards.At(more, block, 0, moreY, leftW)
				local moreH = more.GetStringHeight and more:GetStringHeight() or 0
				if type(moreH) ~= "number" or moreH <= 0 then
					moreH = Cards.Lines(more) * LIST_NOTE_LINE_H
				end
				leftH = math.ceil(moreY + moreH)
			end

			local bodyH
			if stacked then
				local panelH = ListCards.STACKED_PANEL_H
				itemsPanel.panel:ClearAllPoints()
				itemsPanel.panel:SetPoint("TOPLEFT", block, "TOPLEFT", 0, -(leftH + cardGap))
				itemsPanel:Layout(rightW, panelH)
				bodyH = leftH + cardGap + panelH
			else
				itemsPanel.panel:ClearAllPoints()
				itemsPanel.panel:SetPoint("TOPLEFT", block, "TOPLEFT", leftW + gap, 0)
				itemsPanel:Layout(rightW, leftH)
				bodyH = leftH
			end

			local y = bodyH + LIST_FOOT_GAP
			local buttonW, buttonH = button:GetWidth(), button:GetHeight()
			help:SetWidth(math.max(80, w - LIST_FOOT_X - LIST_BUTTON_GAP - buttonW))
			local helpH = Cards.Lines(help) * Cards.DESC_LINE_H
			local footH = math.max(buttonH, helpH)
			Cards.At(help, block, LIST_FOOT_X, y + (footH - helpH) / 2 + 1)
			button:ClearAllPoints()
			button:SetPoint("TOPRIGHT", block, "TOPRIGHT", 0, -math.floor(y + (footH - buttonH) / 2 + 0.5))
			if cached.entry then
				cached.entry.h = math.ceil(y + footH)
			end
			ctx.LayoutPage(key)
		end
		local function Sync()
			cards:Refresh()
			local focus = itemsPanel:GetFocus()
			itemsPanel:ShowItems(focus ~= nil and tickedLists[focus] == true)
			button:SetEnabled(next(tickedLists) ~= nil)
			button:Restyle()
		end
		cached.sync = Sync
		cached.layout = Layout
		listSyncs[key] = Sync
		Sync()
		-- The page gives the block its width, and the width sets its height.
		ctx.LayoutPage(key)
		Layout()
		block:SetScript("OnSizeChanged", function()
			if block:GetWidth() ~= laidW then
				Theme.Window.Resized(block, "config.lists", Layout)
			end
		end)
		-- Nothing is ticked when the page or the search opens (a redraw keeps the ticks), and missing items fill in when shown
		-- and in view.
		block:SetScript("OnShow", function()
			if not cached.moving then ClearTicks() end
			itemsPanel:RefreshItems()
		end)
		if ctx.OnScroll then
			ctx.OnScroll(function()
				if listBlocks[key] == cached and itemsPanel:IsShownOnScreen() then
					itemsPanel:RefreshItems()
				end
			end)
		end
		-- The fonts, the language and the look change the width of the texts. A block that was replaced does nothing.
		ConfigColumns.OnLookChange(function()
			if listSyncs[key] == Sync then Layout() end
		end)
	end

	-- Built only while Agio_AH runs: the shopping lists are its own.
	local function ReadyListsSection(b, page)
		if not Agio.Modules.Has("ah") then return end
		b.Section(CT("cfg_sec_ah_lists"), nil, "cfg_sec_ah_lists", true)
		b.Custom(function(api)
			CreateListsBlock(page, api)
		end, CT("cfg_sec_ah_lists"), nil, { hint = CT("cfg_lists_help"), kw = "cfg_kw_lists" })
	end

	pages["ah"] = function(b, page)
		BuySection(b)
		SellSection(b)
		ColumnsSection(b, page)
		ReadyListsSection(b, page)
	end

	return { pages = pages, EmitOfferColsChanged = EmitOfferColsChanged }
end

return Page
