-- Deals module texts (es neutral / en), registered in the core string registry under the `deals` namespace.
-- DealsStrings.T(key, ...) resolves a key in the client's language; an unknown key returns itself.
-- DirectionLabel and AgeText build the two texts that are composed from parts (a direction and an age).
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.Deals = Agio.Deals or {}

local DealsStrings = {}
Agio.Deals.Strings = DealsStrings

Agio.Strings.Register("deals", {
	title = { es = "Deals", en = "Deals" },
	menu_deals = { es = "Deals", en = "Deals" },
	menu_tag_sync = { es = "SYNC", en = "SYNC" },
	help_line = { es = " · /agio deals", en = " · /agio deals" },
	dir_neutral_to_own = { es = "%s %s %s", en = "%s %s %s" },
	dir_own_to_neutral = { es = "%s %s %s", en = "%s %s %s" },
	house_horde = { es = "Horda", en = "Horde" },
	house_alliance = { es = "Alianza", en = "Alliance" },
	house_neutral = { es = "Blackwater", en = "Blackwater" },
	col_item = { es = "OBJETO", en = "ITEM" },
	col_item_name = { es = "Objeto", en = "Item" },
	col_item_help = { es = "El objeto de cada fila.", en = "The item of each row." },
	col_buy = { es = "COMPRA", en = "BUY" },
	col_buy_name = { es = "Precio de compra", en = "Buy price" },
	col_buy_help = { es = "Precio más bajo donde lo puedes comprar.", en = "The lowest price where you can buy it." },
	col_sell = { es = "VENTA", en = "SELL" },
	col_sell_name = { es = "Precio de venta", en = "Sell price" },
	col_sell_help = { es = "Precio más alto donde lo puedes vender.", en = "The highest price where you can sell it." },
	col_net = { es = "NETO", en = "NET" },
	col_net_name = { es = "Lo que te queda", en = "What you keep" },
	col_net_help = { es = "Venta menos la comisión.", en = "Sale price minus the fee." },
	col_profit = { es = "GANANCIA", en = "PROFIT" },
	col_profit_name = { es = "Ganancia", en = "Profit" },
	col_profit_help = { es = "Lo que ganas por unidad.", en = "What you make per unit." },
	col_margin = { es = "MARGEN", en = "MARGIN" },
	col_margin_name = { es = "Margen (%)", en = "Margin (%)" },
	col_margin_help = { es = "Ganancia en porcentaje.", en = "Profit as a percentage." },
	col_sales = { es = "VENTAS", en = "SALES" },
	col_sales_name = { es = "Ventas por día", en = "Sales per day" },
	col_sales_help = { es = "Ventas por día en esa dirección.", en = "Sales per day in that direction." },
	col_age = { es = "VISTO", en = "SEEN" },
	col_age_name = { es = "Hace cuánto se vio el precio", en = "How long ago the price was seen" },
	col_age_help = { es = "Hace cuánto se vio el precio.", en = "How long ago the price was seen." },
	kind_components = { es = "Componentes", en = "Components" },
	kind_equipment = { es = "Equipamiento", en = "Equipment" },
	kind_others = { es = "Otros", en = "Others" },
	rail_components = { es = "Comp.", en = "Comp." },
	rail_equipment = { es = "Equipo", en = "Equip." },
	rail_others = { es = "Otros", en = "Others" },
	route_header = { es = "Ruta", en = "Route" },
	route_tip = { es = "Cambiar la ruta", en = "Change the route" },
	count = { es = "%d objetos", en = "%d items" },
	status_route = { es = "%s", en = "%s" },
	status_scan = { es = "Actualizando precios: %d/%d", en = "Updating prices: %d/%d" },
	aside_empty = { es = "Elige un objeto para ver su detalle", en = "Pick an item to see its detail" },
	aside_gain = { es = "GANANCIA", en = "PROFIT" },
	aside_margin = { es = "Margen %s · %s", en = "Margin %s · %s" },
	aside_slow = { es = "Lento: vende menos de una unidad al día", en = "Slow: sells less than one unit a day" },
	aside_no_sales = { es = "sin ventas", en = "no sales" },
	aside_sales_day = { es = "%s por día", en = "%s per day" },
	aside_chart = { es = "Últimos precios publicados", en = "Latest published prices" },
	aside_buy_in = { es = "Compra en %s", en = "Buy in %s" },
	aside_sell_in = { es = "Venta en %s", en = "Sell in %s" },
	aside_net = { es = "Neto (comisión %d%%)", en = "Net (%d%% cut)" },
	aside_deposit = { es = "Depósito (%d h)", en = "Deposit (%d h)" },
	aside_no_data = { es = "sin dato", en = "no data" },
	aside_seen = { es = "Visto", en = "Seen" },
	aside_stale = { es = "Dato antiguo", en = "Stale data" },
	aside_houses = { es = "CASA", en = "HOUSE" },
	aside_price = { es = "PRECIO MÁS BAJO", en = "LOWEST PRICE" },
	aside_no_price = { es = "Sin precio", en = "No price" },
	aside_find = { es = "Buscar en la Subasta", en = "Search in the Auction House" },
	subtitle_count = { es = " · %s", en = " · %s" },
	search_placeholder = { es = "Buscar (separa con ;)", en = "Search (separate with ;)" },
	ignored_count = { es = "Ignorados", en = "Ignored" },
	empty_ignored = { es = "No hay objetos ignorados.", en = "No ignored items." },
	btn_ignore = { es = "Ignorar", en = "Ignore" },
	btn_restore = { es = "Restaurar", en = "Restore" },
	footer_deposit = { es = "El depósito no está incluido en la ganancia.", en = "The deposit is not included in the profit." },
	empty_rows = { es = "No hay objetos con ganancia en esta dirección.", en = "No profitable items in this direction." },
	empty_no_prices = {
		es = "Haz un Full Scan en las dos casas para comparar sus precios.",
		en = "Run a Full Scan in both auction houses to compare their prices.",
	},
	warn_stale_file = { es = "Los datos de las casas tienen más de 1 día.", en = "The house data is more than 1 day old." },
	warn_stopped = { es = "Agio Sync está detenido. Últimos datos de hace %s.", en = "Agio Sync is stopped. Latest data: %s old." },
	warn_stopped_no_time = { es = "Agio Sync está detenido.", en = "Agio Sync is stopped." },
	loading_name = { es = "Cargando…", en = "Loading…" },
	building = { es = "Calculando…", en = "Calculating…" },
	toast_open_ah = { es = "Abre la casa de subastas para buscar el objeto.", en = "Open the Auction House to search the item." },
	window_missing = { es = "El módulo Deals no se pudo abrir.", en = "The Deals module could not be opened." },
	refresh_tip = {
		es = "Actualizar los precios de esta lista en la casa de subastas abierta",
		en = "Refresh this list's prices from the open Auction House",
	},
	refresh_route_closed = {
		es = "Esta ruta no usa la casa de subastas abierta.",
		en = "This route does not use the open Auction House.",
	},
	refresh_no_items = { es = "No hay objetos en la lista para actualizar.", en = "There are no items in the list to refresh." },
	refresh_refused = {
		es = "No se pudo actualizar: espera a que termine el otro escaneo.",
		en = "Could not refresh: wait for the other scan to finish.",
	},
	refresh_no_ah = {
		es = "Abre la Casa de Subastas para actualizar sus precios.",
		en = "Open the Auction House to refresh its prices.",
	},
	refresh_unavailable = {
		es = "El refresco necesita Agio Subasta cargado.",
		en = "The refresh needs Agio Auction House loaded.",
	},
	age_now = { es = "ahora", en = "now" },
	age_minutes = { es = "%d min", en = "%d min" },
	age_hours = { es = "%d hrs", en = "%d hrs" },
	age_days = { es = "%d d", en = "%d d" },
	tip_sell_lowest = { es = "Precio más bajo publicado en destino", en = "Lowest listed price at the destination" },
	tip_sell_typical = {
		es = "Precio normal de destino (el más bajo entre el publicado y el normal)",
		en = "Destination normal price (the lower of the listed and the normal price)",
	},
	tip_stale = { es = "Dato de más de 12 h", en = "Data older than 12 h" },
})

-- The text of a key of this module, in the client's language.
---@param key string
---@param ... any  values for the text's format (string.format)
---@return string
function DealsStrings.T(key, ...)
	return Agio.Strings.T("deals", key, ...)
end

-- The arrow between the two houses of a direction: Agio's chevron texture inline, at the height of the text. The game font has no
-- arrow character (a "→" draws as nothing), so the arrow is a texture.
DealsStrings.ARROW = "|T" .. (Agio.Theme and Agio.Theme.Icons and Agio.Theme.Icons.Get("chevron_right") or "") .. ":0|t"

-- The direction label "Blackwater > Horda" (neutral to own) or "Horda > Blackwater" (own to neutral), with ARROW, in the client's
-- language. direction is one entry of Model.Directions(): { key, from, to }. nil for an unknown direction.
---@param direction table
---@return string|nil
function DealsStrings.DirectionLabel(direction)
	if type(direction) ~= "table" or (direction.key ~= "neutral_to_own" and direction.key ~= "own_to_neutral") then
		return nil
	end
	return Agio.Strings.T("deals", "dir_" .. direction.key, DealsStrings.HouseName(direction.from), DealsStrings.ARROW, DealsStrings.HouseName(direction.to))
end

-- The name of a house key ("horde", "alliance", "neutral") in the client's language; the key itself when unknown.
---@param houseKey string
---@return string
function DealsStrings.HouseName(houseKey)
	return Agio.Strings.T("deals", "house_" .. tostring(houseKey))
end

-- The age of a row from an exact age in seconds: "now", "5 min ago", "3 h ago", "2 d ago". nil when it is not known.
---@param ageSec number|nil
---@return string|nil
function DealsStrings.AgeText(ageSec)
	if type(ageSec) ~= "number" then
		return nil
	end
	if ageSec < 60 then
		return DealsStrings.T("age_now")
	end
	if ageSec < 3600 then
		return DealsStrings.T("age_minutes", math.floor(ageSec / 60))
	end
	if ageSec < 86400 then
		return DealsStrings.T("age_hours", math.floor(ageSec / 3600))
	end
	return DealsStrings.T("age_days", math.floor(ageSec / 86400))
end

return DealsStrings
