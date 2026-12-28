local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): one tour per section of the accounting Dashboard (summary, moves, items and the
-- farm tab of Agio_Farm). The window is "dashboard". It walks the section from top to bottom and explains only the main
-- things: 4 to 6 steps per section, each one sentence. The window publishes the period and character pickers
-- (window.periodPicker, window.characterPicker) and each section publishes its zones in window.tourParts[section] (the
-- view's tourParts). Every `at` reads the live frames when its step is shown; a zone that is not on screen (its section is
-- not the open one, the aside is empty) resolves to nil and its step is skipped. The steps never click, select, search, buy,
-- write a preference or change a list: `mouse` only draws the hint of the real click of the zone.

local STRINGS = "tour_accounting"

Agio.Strings.Register(STRINGS, {
	-- Overview (summary): the header pickers, the five figures, the gold chart, the top list.
	summary_filters_title = { es = "Periodo y personaje", en = "Period and character" },
	summary_filters_text = {
		es = "Elige el periodo y el personaje para ver solo las cifras que te interesan.",
		en = "Pick the period and the character to see only the figures you need.",
	},
	summary_figures_title = { es = "Cifras del periodo", en = "Period figures" },
	summary_figures_text = {
		es = "Tu oro actual no depende del periodo; tu ganancia neta es lo vendido menos lo comprado y lo gastado (las ventas cuentan en bruto).",
		en = "Your current gold does not depend on the period; your net gain is what you sold minus what you bought and spent (sales count gross).",
	},
	summary_chart_title = { es = "Oro", en = "Gold" },
	summary_chart_text = {
		es = "Una cuenta nueva empieza en cero y se llena con cada venta que registra Agio.",
		en = "A new account starts at zero and fills with each sale Agio records.",
	},
	summary_top_title = { es = "Lo que más deja", en = "What earns the most" },
	summary_top_text = {
		es = "Qué objetos te dejan más ganancia, del que más deja al que menos.",
		en = "See which items earn you the most, the biggest gain first.",
	},

	-- Movements (moves): the filters and search, the table, the item and its actions.
	moves_filters_title = { es = "Filtros y búsqueda", en = "Filters and search" },
	moves_filters_text = {
		es = "Filtra por tipo o escribe un nombre para encontrar al momento lo que buscas.",
		en = "Filter by type or type a name to find what you need at once.",
	},
	moves_table_title = { es = "Movimientos", en = "Movements" },
	moves_table_text = {
		es = "Cada venta, compra y gasto, del más reciente al más antiguo; haz clic en una fila para elegirla.",
		en = "Every sale, purchase and expense, newest first; click a row to pick it.",
	},
	moves_detail_title = { es = "Detalle del objeto", en = "Item detail" },
	moves_detail_text = {
		es = "Ve cuánto ganaste con el objeto y a qué precio lo vendiste.",
		en = "See what you gained from the item and the price you sold it at.",
	},
	moves_actions_title = { es = "Acciones del objeto", en = "Item actions" },
	moves_actions_text = {
		es = "«Buscar en la Subasta» abre el objeto para comprarlo, si la casa de subastas está abierta.",
		en = "«Search in the Auction House» opens the item to buy, if the house is open.",
	},

	-- Items (items): the search and the table by gain, the item and its actions.
	items_table_title = { es = "Objetos", en = "Items" },
	items_table_text = {
		es = "El objeto que más te deja queda arriba; haz clic en una fila para elegirlo.",
		en = "The item that earns you most sits on top; click a row to pick it.",
	},
	items_detail_title = { es = "Detalle del objeto", en = "Item detail" },
	items_detail_text = {
		es = "Mira cuánto ganas por unidad, con su precio medio de compra y de venta.",
		en = "See your gain per unit, with its average buy and sell prices.",
	},
	items_actions_title = { es = "Acciones del objeto", en = "Item actions" },
	items_actions_text = {
		es = "«Buscar en la Subasta» abre el objeto para comprarlo, si la casa de subastas está abierta.",
		en = "«Search in the Auction House» opens the item to buy, if the house is open.",
	},
	items_columns_title = { es = "Columnas", en = "Columns" },
	items_columns_text = {
		es = "Pasa el ratón por un encabezado para ver qué significa cada columna.",
		en = "Hover a header to see what each column means.",
	},

	-- Farm (farm tab of Agio_Farm): the figures, the sessions, the items of a session.
	farm_kpis_title = { es = "Cifras del periodo", en = "Period figures" },
	farm_kpis_text = {
		es = "Ve cuánto oro y objetos saca el farm, y cuánto oro por hora te rinde.",
		en = "See how much gold and items farming brings in, and the gold per hour.",
	},
	farm_grid_title = { es = "Sesiones", en = "Sessions" },
	farm_grid_text = {
		es = "Cada fila es una sesión: compara duración, oro y objetos para ver qué te rinde más.",
		en = "Each row is a session: compare duration, gold and items to see what pays most.",
	},
	farm_items_title = { es = "Objetos de sesión", en = "Session items" },
	farm_items_text = {
		es = "Pulsa una sesión para ver sus objetos, del más valioso al menos valioso.",
		en = "Click a session to see its items, from the most valuable down.",
	},
	farm_closed_title = { es = "Sesiones cerradas", en = "Closed sessions" },
	farm_closed_text = {
		es = "Solo aparecen sesiones cerradas, al reiniciar el farm; la actual aparece al cerrarla.",
		en = "Only closed sessions show, when you reset farming; the current one shows once closed.",
	},
})

-- The shown frames of a list, or nil when none is shown: the engine joins them into one box.
local function VisibleList(list)
	local out = {}
	for i = 1, #list do
		if list[i]:IsVisible() then
			out[#out + 1] = list[i]
		end
	end
	if #out == 0 then
		return nil
	end
	return out
end

-- The frame when it is on screen, nil otherwise.
local function Visible(frame)
	if frame and frame:IsVisible() then
		return frame
	end
	return nil
end

-- The published zones of a section of the window, or nil.
local function Parts(window, section)
	local all = window and window.tourParts
	return all and all[section] or nil
end

-- The window-level pickers (the period and the character), both on screen, as one zone.
local function Pickers(window)
	if not window then
		return nil
	end
	return VisibleList({ window.periodPicker, window.characterPicker })
end

-- A zone of a section: one frame, or a list of frames (`first` to `last` of the list, all when they are not given).
local function Zone(section, name, first, last)
	return function(window)
		local parts = Parts(window, section)
		local value = parts and parts[name]
		if type(value) == "table" and value.IsVisible == nil then
			local picked = {}
			for i = first or 1, last or #value do
				picked[#picked + 1] = value[i]
			end
			return VisibleList(picked)
		end
		return Visible(value)
	end
end

-- The aside of a section: its item when one is shown, its empty text otherwise.
local function Aside(section)
	return function(window)
		local parts = Parts(window, section)
		if not parts then
			return nil
		end
		return Visible(parts.asideBody) or Visible(parts.asideEmpty)
	end
end

Agio.Tour.Register({
	window = "dashboard",
	section = "summary",
	strings = STRINGS,
	steps = {
		{ at = Pickers, title = "summary_filters_title", text = "summary_filters_text" },
		{ at = Zone("summary", "kpis"), title = "summary_figures_title", text = "summary_figures_text" },
		{ at = Zone("summary", "chart"), title = "summary_chart_title", text = "summary_chart_text" },
		{ at = Zone("summary", "top"), title = "summary_top_title", text = "summary_top_text" },
	},
})

Agio.Tour.Register({
	window = "dashboard",
	section = "moves",
	strings = STRINGS,
	steps = {
		{ at = Zone("moves", "filters"), title = "moves_filters_title", text = "moves_filters_text" },
		{ at = Zone("moves", "table"), title = "moves_table_title", text = "moves_table_text", mouse = "left" },
		{ at = Aside("moves"), title = "moves_detail_title", text = "moves_detail_text" },
		{ at = Zone("moves", "actions"), title = "moves_actions_title", text = "moves_actions_text", mouse = "left" },
	},
})

Agio.Tour.Register({
	window = "dashboard",
	section = "items",
	strings = STRINGS,
	steps = {
		{ at = Zone("items", "table"), title = "items_table_title", text = "items_table_text", mouse = "left" },
		{ at = Aside("items"), title = "items_detail_title", text = "items_detail_text" },
		{ at = Zone("items", "actions"), title = "items_actions_title", text = "items_actions_text", mouse = "left" },
		{ at = Zone("items", "table"), title = "items_columns_title", text = "items_columns_text" },
	},
})

Agio.Tour.Register({
	window = "dashboard",
	section = "farm",
	strings = STRINGS,
	steps = {
		{ at = Zone("farm", "kpis"), title = "farm_kpis_title", text = "farm_kpis_text" },
		{ at = Zone("farm", "grid"), title = "farm_grid_title", text = "farm_grid_text" },
		{ at = Zone("farm", "body"), title = "farm_items_title", text = "farm_items_text", mouse = "left" },
		{ at = Zone("farm", "grid"), title = "farm_closed_title", text = "farm_closed_text" },
	},
})
