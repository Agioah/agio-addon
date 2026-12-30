-- Configuration window: the Auction House page ("ah"), one column of sections: Comprar (the purchase preferences and the
-- layout reset), Vender (the sell duration), Listas prehechas (import and reset of the lists Agio delivers) and Columnas (the
-- offer columns grid).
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
	-- and the layout reset), Vender (the default duration), Listas prehechas (the ready-made lists) and Columnas (the offer grid);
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

	-- =========================================================================
	-- Ready-made lists (#260): actions on the player's shopping lists, not preferences. They apply at once, so they are outside
	-- Save and Cancel, and no reset hook (PageReset) is registered: a reset of the page or of every setting never touches them.
	-- =========================================================================
	local Prebuilt = Agio.PrebuiltLists

	-- The live rows of the section, by page (the page itself, or the search results) and row: a rebuilt page replaces its rows.
	local listRowSyncs = {}

	local function SyncListRows()
		for _, sync in pairs(listRowSyncs) do sync() end
	end

	-- The name of a ready-made list as the shopping lists window shows it (the player may have renamed it), or the name it is
	-- delivered with while the player does not have it.
	local function ReadyListName(preset)
		local list = Prebuilt.FindList(Agio.db, preset.key)
		local BuyLists = Agio.MODULES and Agio.MODULES.BuyLists
		if list and BuyLists then return BuyLists.LabelOf(list) end
		return Agio.Strings.T("welcome", preset.nameKey)
	end

	-- An action changed the lists: every open window that shows them follows at once (these rows listen too).
	local function ListsChanged(text, kind)
		if Agio.Events and Agio.Events.Emit then Agio.Events.Emit("AH_LISTS_CHANGED") end
		Agio.Kit.Notify(text, kind)
	end

	local function ImportMissingLists()
		local created = Prebuilt.Import(Agio.db, Prebuilt.MissingKeys(Agio.db))
		if created == 0 then
			Agio.Kit.Notify(CT("cfg_lists_none_missing"), "info")
			return
		end
		ListsChanged(CT("cfg_lists_imported_all", created), "success")
	end

	-- The button of a row: a missing list is imported; a list the player has is reset, once the player confirms what is lost.
	local function ImportOrReset(preset)
		if not Prebuilt.IsPresent(Agio.db, preset.key) then
			Prebuilt.Import(Agio.db, { preset.key })
			ListsChanged(CT("cfg_lists_imported", ReadyListName(preset)), "success")
			return
		end
		ctx.Confirm(CT("cfg_lists_reset_title"), CT("cfg_lists_reset_msg", ReadyListName(preset)), CT("cfg_reset"), function()
			Prebuilt.Reset(Agio.db, preset.key)
			ListsChanged(CT("cfg_lists_reset_toast", ReadyListName(preset)), "success")
		end)
	end

	-- A row with one button whose texts follow the lists. `spec`: { id, label, hintFn, buttonFn, onClick, nameFn?, dimFn? }.
	local function ListRow(b, spec)
		local rowOpts = { hintFn = spec.hintFn, kw = "cfg_kw_lists" }
		b.Custom(function(api)
			local button
			local r = api.ControlRow(spec.label, function(row)
				button = ctx.SmallButton(row, spec.buttonFn(), spec.onClick)
				button._readyList = spec.id
				return { button }
			end, rowOpts)
			local function Sync()
				if spec.nameFn then r.txt:SetText(spec.nameFn()) end
				button._label:SetText(spec.buttonFn())
				button:Fit()
				button:SetAlpha(spec.dimFn and spec.dimFn() and 0.45 or 1)
				r.Refit()
			end
			listRowSyncs[api.LayoutKey .. ":" .. spec.id] = Sync
			api.AddSync(Sync)
		end, spec.label, nil, rowOpts)
	end

	-- Built only while Agio_AH runs: the shopping lists are its own.
	local function ReadyListsSection(b)
		if not Agio.Modules.Has("ah") then return end
		b.Section(CT("cfg_sec_ah_lists"), nil, "cfg_sec_ah_lists")
		ListRow(b, {
			id = "all",
			label = CT("cfg_lists_all"),
			hintFn = function() return CT("cfg_lists_all_help") end,
			buttonFn = function() return CT("cfg_lists_import_missing") end,
			dimFn = function() return #Prebuilt.MissingKeys(Agio.db) == 0 end,
			onClick = ImportMissingLists,
		})
		local catalog = Prebuilt.Catalog()
		for i = 1, #catalog do
			local preset = catalog[i]
			local function Present() return Prebuilt.IsPresent(Agio.db, preset.key) end
			ListRow(b, {
				id = preset.key,
				label = Agio.Strings.T("welcome", preset.nameKey),
				nameFn = function() return ReadyListName(preset) end,
				hintFn = function() return CT(Present() and "cfg_lists_present" or "cfg_lists_absent") end,
				buttonFn = function() return CT(Present() and "cfg_reset" or "cfg_lists_import") end,
				onClick = function() ImportOrReset(preset) end,
			})
		end
	end

	if Agio.Events and Agio.Events.On then
		Agio.Events.On("AH_LISTS_CHANGED", SyncListRows)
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

	pages["ah"] = function(b, page)
		BuySection(b)
		SellSection(b)
		ReadyListsSection(b)
		ColumnsSection(b, page)
	end

	return { pages = pages, EmitOfferColsChanged = EmitOfferColsChanged }
end

return Page
