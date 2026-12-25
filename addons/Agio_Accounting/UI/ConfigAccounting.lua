-- Configuration window: Accounting page, one column of two sections. "General" (the window section): the window reset (the
-- owned-stock sources are a core preference of the Data page). "Columnas": the columns of the grid of the core catalog "acc"
-- (the list, order, preview, reset) through the shared block; the Objetos table of the window reads the same grid live.
-- The module switch of the header turns the addon on and off (Agio_Accounting), so the page has no switch of its own.
-- Built by ConfigWindow through the configPage.build of Agio_Accounting (Agio_Accounting.lua): `ctx` carries the window
-- helpers (theme, texts, the page builder); `Create` returns the page builders by page key.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}
Agio.UI.ConfigPages = Agio.UI.ConfigPages or {}

-- The labels and help lines of the core grid "acc" (Core/GridColumns.lua, keys col_*) for the Columns section, in the cfg
-- namespace as cfg_acc_col_* (the page's own keys), matching the prototype's colAcc catalog.
Agio.Strings.Register("cfg", {
	cfg_acc_col_item = { es = "OBJETO", en = "ITEM" },
	cfg_acc_col_item_name = { es = "Objeto", en = "Item" },
	cfg_acc_col_item_help = { es = "El objeto de cada fila.", en = "The item of each row." },
	cfg_acc_col_bought = { es = "COMPRADOS", en = "BOUGHT" },
	cfg_acc_col_bought_name = { es = "Comprados", en = "Bought" },
	cfg_acc_col_bought_help = { es = "Unidades compradas.", en = "Units bought." },
	cfg_acc_col_spent = { es = "GASTADO", en = "SPENT" },
	cfg_acc_col_spent_name = { es = "Gastado", en = "Spent" },
	cfg_acc_col_spent_help = { es = "Oro gastado en compras.", en = "Gold spent on purchases." },
	cfg_acc_col_sold = { es = "VENDIDOS", en = "SOLD" },
	cfg_acc_col_sold_name = { es = "Vendidos", en = "Sold" },
	cfg_acc_col_sold_help = { es = "Unidades vendidas.", en = "Units sold." },
	cfg_acc_col_received = { es = "COBRADO", en = "RECEIVED" },
	cfg_acc_col_received_name = { es = "Cobrado", en = "Received" },
	cfg_acc_col_received_help = { es = "Oro cobrado en ventas.", en = "Gold received from sales." },
	cfg_acc_col_balance = { es = "BALANCE", en = "BALANCE" },
	cfg_acc_col_balance_name = { es = "Balance", en = "Balance" },
	cfg_acc_col_balance_help = { es = "Cobrado menos gastado.", en = "Received minus spent." },
	cfg_acc_col_avg_sale = { es = "VENTA/U", en = "SALE/U" },
	cfg_acc_col_avg_sale_name = { es = "Venta promedio", en = "Average sale" },
	cfg_acc_col_avg_sale_help = { es = "Precio medio por unidad vendida.", en = "Average price per unit sold." },
	cfg_acc_col_avg_cost = { es = "COSTO/U", en = "COST/U" },
	cfg_acc_col_avg_cost_name = { es = "Costo por unidad", en = "Average cost" },
	cfg_acc_col_avg_cost_help = { es = "Coste medio por unidad.", en = "Average cost per unit." },
	cfg_acc_col_stock = { es = "PENDIENTE", en = "PENDING" },
	cfg_acc_col_stock_name = { es = "Pendiente", en = "Pending" },
	cfg_acc_col_stock_help = { es = "Objetos comprados que aún no has vendido.", en = "Items bought that you have not sold yet." },
	cfg_acc_col_held = { es = "TIENES", en = "HELD" },
	cfg_acc_col_held_name = { es = "Tienes", en = "Held" },
	cfg_acc_col_held_help = { es = "Unidades que tienes ahora.", en = "Units you have now." },
	cfg_acc_col_margin = { es = "MARGEN", en = "MARGIN" },
	cfg_acc_col_margin_name = { es = "Margen", en = "Margin" },
	cfg_acc_col_margin_help = { es = "Margen de beneficio.", en = "Profit margin." },
	cfg_acc_col_expired = { es = "EXPIRADOS", en = "EXPIRED" },
	cfg_acc_col_expired_name = { es = "Expirados", en = "Expired" },
	cfg_acc_col_expired_help = { es = "Subastas que expiraron sin venta.", en = "Auctions that expired unsold." },
	cfg_acc_col_lost = { es = "PERDIDO", en = "LOST" },
	cfg_acc_col_lost_name = { es = "Perdido", en = "Lost" },
	cfg_acc_col_lost_help = { es = "Oro perdido por subastas expiradas.", en = "Gold lost on expired auctions." },
})

local Page = {}
Agio.UI.ConfigPages.Accounting = Page

---@param ctx table the window helpers (see ConfigWindow)
---@return { pages: table<string, fun(b: table, page: Frame, tracked: table)> }
function Page.Create(ctx)
	local CT = ctx.CT
	local pages = {}

	-- The General content, first on the page: the window's position and size.
	local function GeneralSection(b)
		b.Section(CT("cfg_sec_window"), nil, "cfg_sec_window")
		b.Action(CT("cfg_acc_reset_win"), {
			{ label = CT("cfg_reset"), fn = function()
				if Agio.db and type(Agio.db.windowLayout) == "table" then
					Agio.db.windowLayout.dashboard = nil
				end
				Agio.Kit.Notify(CT("cfg_acc_reset_done"), "success")
			end },
		})
	end

	-- Columns of the core grid catalog "acc" (Core/GridColumns.lua): the item column is
	-- fixed and locked first; the list shows and hides and orders the others, the preview shows the header and two
	-- placeholder rows.
	local function AccountingGridSpec()
		local GC = Agio.GridColumns
		return {
			gridId = "acc",
			label = CT("cfg_cols_label_acc"),
			labelOf = function(labelKey) return CT("cfg_acc_" .. labelKey) end,
			samples = Agio.UI.ConfigColumns.SampleRows(GC.FixedKey("acc"), CT("cfg_cols_sample_name"), GC.DefaultOrder("acc")),
		}
	end

	-- The block's height is the track's height of its row; a font change re-stacks the page ("accounting").
	local function ColumnsSection(b, page)
		b.Section(CT("cfg_sec_columns"), true, "cfg_sec_columns")
		b.Custom(function(api)
			local entry
			local spec = AccountingGridSpec()
			spec.live = api.Filter == nil
			spec.onHeight = function(h)
				if entry then
					entry.h = h
					ctx.LayoutPage("accounting")
				end
			end
			local container, h = Agio.UI.ConfigColumns.Create(ctx, page, spec)
			entry = api.Track(container, h)
		end, CT("cfg_cols_label_acc"), { "accColumns", "accColumnOrder", "accColumnAlign" }, { kw = "cfg_kw_columns" })
	end

	-- The page is one column: the General section, then the Columns section.
	pages["accounting"] = function(b, page)
		GeneralSection(b)
		ColumnsSection(b, page)
	end

	return { pages = pages }
end

return Page
