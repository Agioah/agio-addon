local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio_Accounting, the module entry. It declares the accounting to the core (Agio.Modules.Register): its configuration
-- page, its two preferences (the columns of the By item grid), its entry of the minimap menu, and its two tabs in the
-- Dashboard window. The Dashboard host is part of the core (`Agio.UI.DashboardFrame`).
--
-- Installed and enabled, this addon is the only code that reads or writes the accounting stores (the `accounting` table of
-- AgioDB). Disabled or not installed, it leaves no trace: no tab, no page, no minimap line, no event hook, no saved write
-- and no log. The core only emits the events the accounting listens to (Core/Contracts.lua) and keeps no accounting data.

Agio.Strings.Register("dashboard", {
	dash_tab_summary = { es = "Visión general", en = "Overview" },
	dash_tab_moves = { es = "Movimientos", en = "Movements" },
	-- The names under the icons of the narrow bar.
	dash_tab_summary_short = { es = "General", en = "Overview" },
	dash_tab_moves_rail = { es = "Movim.", en = "Moves" },
	dash_tab_items = { es = "Objetos", en = "Items" },
})
Agio.Strings.Register("accounting", {
	menu_accounting = { es = "Contabilidad", en = "Accounting" },
})

local function DashboardText(key)
	return Agio.Strings.T("dashboard", key)
end

-- The configuration page of the module: built by the configuration window with its helpers (Agio_Accounting/UI/ConfigAccounting.lua).
local function BuildConfigPage(ctx)
	return Agio.UI.ConfigPages.Accounting.Create(ctx)
end

-- The minimap menu entry "Contabilidad" opens the Dashboard window, which shows the tabs of the accounting.
local function OpenDashboard()
	if Agio.UI.ShowDashboard then
		Agio.UI.ShowDashboard()
	end
end

Agio.Modules.Register({
	key = "accounting",
	addon = "Agio_Accounting",
	ns = "accounting",
	configPage = { key = "accounting", labelKey = "cfg_mod_accounting", descKey = "cfg_desc_accounting", order = 50, build = BuildConfigPage },
	schema = {
		Agio.ConfigSchema.Field("accColumns", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.ACCOUNTING,
			Agio.GridColumns.DefaultVisible("acc"), { booleanMap = true }),
		Agio.ConfigSchema.Field("accColumnOrder", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.ACCOUNTING,
			Agio.GridColumns.DefaultOrder("acc")),
		Agio.ConfigSchema.Field("accColumnAlign", Agio.Enums.ConfigKind.TABLE, Agio.Enums.ConfigPage.ACCOUNTING,
			Agio.GridColumns.DefaultAlign("acc")),
	},
})

Agio.Modules.RegisterMinimapMenuEntry({
	key = "accounting",
	ns = "accounting",
	labelKey = "menu_accounting",
	icon = "menu_accounting",
	order = 20,
	onClick = OpenDashboard,
})

-- The Dashboard sections: "Visión general" (summary), "Movimientos" (moves) and "Objetos" (items). The window builds them on
-- its first opening. Movimientos and Objetos have an aside (the item detail). The character filter offers the characters of
-- the ledger (Agio.AccountingWindow.Characters).
local Dashboard = Agio.UI.DashboardFrame
if Dashboard and Dashboard.RegisterTab then
	Dashboard.RegisterTab({
		key = "summary",
		order = 10,
		label = function() return DashboardText("dash_tab_summary") end,
		rail = function() return DashboardText("dash_tab_summary_short") end,
		build = function(host, ctx) return Agio.UI.SummaryTab.Create(host, ctx) end,
	})
	Dashboard.RegisterTab({
		key = "moves",
		order = 20,
		aside = true,
		label = function() return DashboardText("dash_tab_moves") end,
		rail = function() return DashboardText("dash_tab_moves_rail") end,
		build = function(host, ctx) return Agio.UI.MovesTab.Create(host, ctx) end,
	})
	Dashboard.RegisterTab({
		key = "items",
		order = 30,
		aside = true,
		label = function() return DashboardText("dash_tab_items") end,
		build = function(host, ctx) return Agio.UI.ItemsTab.Create(host, ctx) end,
	})
	Dashboard.RegisterCharacters(function()
		return Agio.AccountingWindow.Characters(Agio.Accounting.Store())
	end)
	-- The days decoded for the window are released when it closes (the idle check releases them too, Core/AccountingLedger.lua).
	Dashboard.OnHide(function()
		Agio.AccountingLedger.Release("window.closed")
	end)
end

-- Expose the last 14 days of accounting entries to PriceEngine without coupling the core to this optional module (#224).
if Agio.PriceEngine and type(Agio.PriceEngine.RegisterOwnSalesReader) == "function" then
	Agio.PriceEngine.RegisterOwnSalesReader(function(fromDay, toDay)
		local acc = Agio.db and Agio.db.accounting
		if type(acc) ~= "table" or not Agio.AccountingLedger then
			return nil
		end
		return Agio.AccountingLedger.EntriesBetween(acc, fromDay, toDay)
	end)
end

-- The items of the ledger with a movement in the last 90 days keep their price history (Core/HistoryStore.lua). The ledger
-- is read through Agio.AccountingLedger, only for the days of that window.
local LEDGER_WINDOW_SEC = 90 * 86400
Agio.HistoryStore.RegisterRelevance("ledger", function(add)
	local acc = Agio.db and Agio.db.accounting
	if type(acc) ~= "table" then
		return
	end
	local now = Agio.Client.Time()
	local cutoff = now - LEDGER_WINDOW_SEC
	-- One day of margin: a movement stored without its local day carries its UTC day, so the instant test decides.
	local entries = Agio.AccountingLedger.EntriesBetween(acc, Agio.LocalTime.DayOf(cutoff) - 1, nil)
	for i = 1, #entries do
		local entry = entries[i]
		if entry.itemKey and (tonumber(entry.ts) or 0) >= cutoff then
			add(entry.itemKey)
		end
	end
end)

-- The item names of the items the accounting stores are requested at login (the item catalog seeds them, as it did when
-- accounting was part of the core).
Agio.OnReady(function()
	Agio.SafeCall("accounting", "items.seed", Agio.Accounting.SeedItemNames)
end)
