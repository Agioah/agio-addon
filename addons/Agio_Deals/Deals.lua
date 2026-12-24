-- Entry of the Deals module (Agio_Deals): the slash commands and the house price listener. The window is
-- Agio.UI.DealsWindow (UI/DealsWindow.lua); the rules are Agio.Deals.Model (Core/DealsModel.lua).
-- Nothing here buys: the module only lists the trades and searches an item in the open Auction House.
local Agio = _G.Agio or {}
_G.Agio = Agio

local EVENTS = Agio.Contracts.EVENTS
local Strings = Agio.Deals.Strings

local function Window()
	return Agio.UI and Agio.UI.DealsWindow or nil
end

-- /agio deals opens or closes the window. No chat output: a failure is a toast.
local function ToggleWindow()
	local window = Window()
	if window and type(window.Toggle) == "function" then
		Agio.SafeCall("deals", "window.toggle", window.Toggle)
	else
		Agio.Log("warn", "deals", "window.missing", "The Deals window is not loaded")
		Agio.Kit.Notify(Strings.T("window_missing"), "error")
	end
	return nil
end

-- The minimap menu opens the window (it does not close it when it is open already): Show, not Toggle.
local function ShowWindow()
	local window = Window()
	if window and type(window.Show) == "function" then
		Agio.SafeCall("deals", "window.show", window.Show)
	else
		Agio.Log("warn", "deals", "window.missing", "The Deals window is not loaded")
		Agio.Kit.Notify(Strings.T("window_missing"), "error")
	end
end

-- The Deals grid (Core/GridColumns.lua): the item column is fixed and first; the others are shown or hidden and ordered by
-- the configuration. It is registered before the preference schema below reads its defaults.
Agio.GridColumns.Register("deals", {
	prefKey = "dealsColumns",
	orderKey = "dealsColumnOrder",
	alignKey = "dealsColumnAlign",
	columns = {
		{ key = "name", labelKey = "col_item", nameKey = "col_item_name", helpKey = "col_item_help", fixed = true, weight = 2.2 },
		{ key = "buy", labelKey = "col_buy", nameKey = "col_buy_name", helpKey = "col_buy_help", weight = 1.0 },
		{ key = "sell", labelKey = "col_sell", nameKey = "col_sell_name", helpKey = "col_sell_help", weight = 1.0 },
		{ key = "net", labelKey = "col_net", nameKey = "col_net_name", helpKey = "col_net_help", weight = 1.0, default = false },
		{ key = "profit", labelKey = "col_profit", nameKey = "col_profit_name", helpKey = "col_profit_help", weight = 1.0 },
		{ key = "margin", labelKey = "col_margin", nameKey = "col_margin_name", helpKey = "col_margin_help", weight = 0.8 },
		{ key = "sales", labelKey = "col_sales", nameKey = "col_sales_name", helpKey = "col_sales_help", weight = 0.8, default = false },
		{ key = "age", labelKey = "col_age", nameKey = "col_age_name", helpKey = "col_age_help", weight = 1.0 },
	},
})

-- The module's registration (Agio.Modules): its configuration page and the /agio deals subcommand. Both work
-- without Agio Sync.
Agio.Modules.Register({
	key = "deals",
	addon = "Agio_Deals",
	ns = "deals",
	configPage = {
		key = "deals",
		labelKey = "cfg_mod_deals",
		descKey = "cfg_desc_deals",
		order = 60,
		usesSync = true,
		build = function(ctx) return Agio.UI.ConfigPages.Deals.Create(ctx) end,
	},
	-- The Deals preferences (Agio_Deals/Core/DealsModel.lua, UI/DealsWindow.lua). The grid columns: which
	-- movable columns the window shows (a map by column name) and their order. dealsDirections: which of the two directions
	-- are offered (a map keyed by direction key; at least one stays on, the configuration window refuses to turn off the last
	-- one). dealsOpenDirection: the direction shown when the window opens (an off one reads as the first one on). dealsOnlyWithSales:
	-- the window lists only items with sales. dealsOpenKind: the tab the window opens on: "components" (Trade Goods), "equipment"
	-- (weapons and armor) or "others" (every other item). dealsHiddenItems (state, account-wide): the items ignored in the
	-- Deals window (Agio.Deals.Hidden, Core/DealsHidden.lua), a set by item id.
	schema = {
		Agio.ConfigSchema.Field("dealsColumns", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.DEALS,
			Agio.GridColumns.DefaultVisible("deals"), { booleanMap = true }),
		Agio.ConfigSchema.Field("dealsColumnOrder", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.DEALS,
			Agio.GridColumns.DefaultOrder("deals")),
		Agio.ConfigSchema.Field("dealsColumnAlign", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.DEALS,
			Agio.GridColumns.DefaultAlign("deals")),
		Agio.ConfigSchema.Field("dealsDirections", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.DEALS,
			{ neutral_to_own = true, own_to_neutral = true }, { booleanMap = true }),
		Agio.ConfigSchema.Field("dealsOpenDirection", Agio.Enums.ConfigKind.STRING, Agio.Enums.ConfigPage.DEALS, "neutral_to_own",
			{ choices = { "neutral_to_own", "own_to_neutral" } }),
		Agio.ConfigSchema.Field("dealsOnlyWithSales", Agio.Enums.ConfigKind.BOOLEAN, Agio.Enums.ConfigPage.DEALS, false),
		Agio.ConfigSchema.Field("dealsOpenKind", Agio.Enums.ConfigKind.STRING, Agio.Enums.ConfigPage.DEALS, "others",
			{ choices = { "components", "equipment", "others" } }),
		Agio.ConfigSchema.Field("dealsHiddenItems", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.STATE, {}),
	},
	slash = {
		{
			name = "deals",
			helpKey = "help_line",
			handler = ToggleWindow,
		},
	},
})

-- The minimap menu entry "Deals": its SYNC tag says that it is better with Agio Sync.
Agio.Modules.RegisterMinimapMenuEntry({
	key = "deals",
	ns = "deals",
	labelKey = "menu_deals",
	tagKey = "menu_tag_sync",
	icon = "menu_deals",
	order = 30,
	onClick = ShowWindow,
})

-- Agio Sync comes or goes while the window is open: the rows and the notices are built again.
Agio.Sync.OnFeatureChange("deals", function()
	local window = Window()
	if window and type(window.IsShown) == "function" and window.IsShown() then
		Agio.SafeCall("deals", "window.syncChanged", window.OnHousePricesUpdated, nil)
	end
end)
