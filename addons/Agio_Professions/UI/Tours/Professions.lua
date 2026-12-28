local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): one tour per section of the professions window and one for the material list.
-- Each tour walks its window from the top to the bottom as the eye reads it and explains only the main things. Each `at`
-- reads the frames the window publishes in its `tourParts` (the advisor's per section, the list's on its frame), returns
-- the shown ones (a single frame, a list joined by the engine, or nil when the zone is not there), creates nothing and never
-- clicks, selects, searches, buys or writes. `mouse` lights a mouse button for a real action of the zone. The texts are in
-- Agio.Strings namespace "tour_professions": one sentence each, es (neutral, "tú") and en.

local TEXTS = {
	-- Professions window: Profit (advisor, section "profit") ---------------------
	profit_header_title = { es = "Profesión y ajustes", en = "Profession and settings" },
	profit_header_text = {
		es = "Cambia de profesión aquí; el engranaje fija la comisión de la casa y la antigüedad de los precios.",
		en = "Switch profession here; the gear sets the house cut and how old the prices can be.",
	},
	profit_filters_title = { es = "Filtros y precios", en = "Filters and prices" },
	profit_filters_text = {
		es = "Busca por nombre, muestra solo las rentables y Recargar recalcula con los precios más recientes.",
		en = "Search by name, show only profitable recipes, and Reload recalculates with the latest prices.",
	},
	profit_list_title = { es = "Recetas y ganancia", en = "Recipes and profit" },
	profit_list_text = {
		es = "Ordenadas por ganancia, ves costo y venta de cada receta; haz clic para ver sus materiales.",
		en = "Sorted by profit, you see the cost and sale of each recipe; click one to see its materials.",
	},
	profit_detail_title = { es = "Detalle de receta", en = "Recipe detail" },
	profit_detail_text = {
		es = "Con una receta elegida ves su ganancia neta, y Buscar materiales en la Subasta la busca allí.",
		en = "With a recipe picked you see its net profit, and Search materials in the Auction House looks them up there.",
	},

	-- Professions window: Crafting (section "recipes", the craft queue) ----------
	recipes_filters_title = { es = "Filtros", en = "Filters" },
	recipes_filters_text = {
		es = "Muestra solo las recetas que conoces, así no apuntas una que no puedes fabricar.",
		en = "Show only the recipes you know, so you do not queue one you cannot craft.",
	},
	recipes_list_title = { es = "Añadir a cola", en = "Add to queue" },
	recipes_list_text = {
		es = "Pulsa + para apuntar una receta; el máximo usa los materiales de tus bolsas.",
		en = "Press + to queue a recipe; max uses the materials in your bags.",
	},
	recipes_craft_title = { es = "Fabricar siguiente", en = "Craft next" },
	recipes_craft_text = {
		es = "Fabrica una unidad por clic de la primera receta. Si es un encantamiento, puedes elegir el objeto objetivo o usar el ratón.",
		en = "Craft one item per click from the first recipe. For an enchant, pick a target item or use the mouse.",
	},
	recipes_matlist_title = { es = "Lista de materiales", en = "Material list" },
	recipes_matlist_text = {
		es = "Te muestra todo lo que necesita la cola; Vaciar cola quita todo tras confirmar.",
		en = "Shows everything the queue needs; Clear queue removes it all after you confirm.",
	},

	-- Professions window: Materials (section "materials") ----------------------
	materials_total_title = { es = "Total de compra", en = "Total purchase" },
	materials_total_text = {
		es = "Ves cuánto cuesta comprar lo que falta para la cola, sin lo de tus bolsas; Despegar la abre en otra ventana.",
		en = "See what buying what is missing costs, not counting your bags; Detach opens it in its own window.",
	},
	materials_filters_title = { es = "Filtros", en = "Filters" },
	materials_filters_text = {
		es = "Oculta los orígenes que no quieres ver: AH, NPC o Craft.",
		en = "Hide the sources you do not want to see: AH, NPC or Craft.",
	},
	materials_rows_title = { es = "Buscar material", en = "Search material" },
	materials_rows_text = {
		es = "Cada fila muestra lo necesario, lo de bolsas y lo que falta; clic en una fila AH para buscarla en la Subasta.",
		en = "Each row shows the need, the bags and what is left; click an AH row to search it at the Auction House.",
	},
	materials_empty_title = { es = "Cola vacía", en = "Empty queue" },
	materials_empty_text = {
		es = "Con la cola vacía no hay nada que comprar: añade recetas en Fabricación.",
		en = "With an empty queue there is nothing to buy: add recipes in Crafting.",
	},

	-- Professions window: Cooldowns (section "alts") ----------------------------
	alts_rows_title = { es = "Personajes", en = "Characters" },
	alts_rows_text = {
		es = "Una fila por personaje con profesión; 'Lista' significa que ya puede volver a fabricar.",
		en = "One row per character with a profession; 'Ready' means it can craft again.",
	},
	alts_follow_title = { es = "Seguir", en = "Follow" },
	alts_follow_text = {
		es = "Marca Seguir en los personajes que quieres contar en el resumen.",
		en = "Tick Follow on the characters you want counted in the summary.",
	},
	alts_kpi_title = { es = "Listos", en = "Ready" },
	alts_kpi_text = {
		es = "Cuenta los personajes con una reutilización lista; debajo, cuántos sigues de todos.",
		en = "Counts the characters with a cooldown ready; below, how many you follow out of all.",
	},
	alts_detail_title = { es = "Detalle del personaje", en = "Character detail" },
	alts_detail_text = {
		es = "Haz clic en un personaje para ver su clase, sus profesiones y su reutilización.",
		en = "Click a character to see its class, professions and cooldown.",
	},

	-- Professions window: Unknown recipes (section "unknown") -------------------
	unknown_all_title = { es = "Buscar en subasta", en = "Search on AH" },
	unknown_all_text = {
		es = "Busca de una vez todas las recetas comerciables de la lista en la Subasta.",
		en = "Search every tradeable recipe in the list at the Auction House at once.",
	},
	unknown_search_title = { es = "Buscar y filtrar", en = "Search and filter" },
	unknown_search_text = {
		es = "Encuentra una receta que no conoces por su nombre, y filtra si se vende en la Subasta.",
		en = "Find a recipe you do not know by its name, and filter by whether the Auction House sells it.",
	},
	unknown_rows_title = { es = "Recetas sin conocer", en = "Unknown recipes" },
	unknown_rows_text = {
		es = "Haz clic en Buscar para ver la receta en la Subasta; PRECIO es el del objeto de enseñanza más barato.",
		en = "Click Search to look the recipe up at the Auction House; PRICE is that of its cheapest teaching item.",
	},
	unknown_empty_title = { es = "Sin profesión", en = "No profession" },
	unknown_empty_text = {
		es = "Sin profesión abierta, te pide abrir una para ver sus recetas sin conocer.",
		en = "With no profession open, it asks you to open one to see its unknown recipes.",
	},

	-- Material list (floating window "matlist") ---------------------------------
	matlist_window_title = { es = "Ventana flotante", en = "Floating window" },
	matlist_window_text = {
		es = "Se queda abierta al cerrar la ventana de profesiones; arrástrala para moverla.",
		en = "It stays open when you close the professions window; drag it to move it.",
	},
	matlist_rows_title = { es = "Materiales a comprar", en = "Materials to buy" },
	matlist_rows_text = {
		es = "La cantidad es lo que falta; Completo significa que ya lo tienes en bolsas; marca la casilla al comprarlo.",
		en = "The quantity is what is left to buy; Complete means your bags hold it; tick the box when you buy it.",
	},
	matlist_status_title = { es = "Resumen", en = "Summary" },
	matlist_status_text = {
		es = "Abajo ves cuántos materiales hay y cuánto cuesta comprar lo que falta, sin lo de tus bolsas.",
		en = "At the bottom, see how many materials there are and what buying what is left costs.",
	},
	matlist_empty_title = { es = "Lista vacía", en = "Empty list" },
	matlist_empty_text = {
		es = "Con la cola vacía, añade recetas en Profesiones > Fabricación para llenarla.",
		en = "With an empty queue, add recipes in Professions > Crafting to fill it.",
	},
}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("tour_professions", TEXTS)
end

--- The frame a tour zone names in the window's `tourParts` (its section), or nil. Reads only.
---@param window table|nil the window frame
---@param section string the section id
---@param name string the zone's name in that section
---@return table|nil
local function Part(window, section, name)
	local parts = type(window) == "table" and window.tourParts or nil
	local zone = type(parts) == "table" and parts[section] or nil
	return type(zone) == "table" and zone[name] or nil
end

--- The frame of a zone of the material list (its own window, no section), or nil. Reads only.
---@param window table|nil
---@param name string
---@return table|nil
local function Own(window, name)
	local parts = type(window) == "table" and window.tourParts or nil
	return type(parts) == "table" and parts[name] or nil
end

--- The zone of a step from its frames: the ones on screen, as one frame or a list (the engine joins it), or nil when none is
--- shown. A zone with two frames is one step (for example the search box and the filter button of the same row).
---@param ... table|nil the frames of the zone
---@return table|table[]|nil
local function Zone(...)
	local shown = {}
	for i = 1, select("#", ...) do
		local frame = select(i, ...)
		if type(frame) == "table" and frame.IsShown and frame:IsShown() then
			shown[#shown + 1] = frame
		end
	end
	if #shown == 0 then
		return nil
	end
	if #shown == 1 then
		return shown[1]
	end
	return shown
end

if Agio.Tour and Agio.Tour.Register then
	Agio.Tour.Register({
		window = "advisor",
		section = "profit",
		strings = "tour_professions",
		steps = {
			{
				at = function(w) return Zone(Part(w, "profit", "picker"), Part(w, "profit", "gear")) end,
				title = "profit_header_title",
				text = "profit_header_text",
			},
			{
				at = function(w) return Zone(Part(w, "profit", "search"), Part(w, "profit", "filters"), Part(w, "profit", "reload")) end,
				title = "profit_filters_title",
				text = "profit_filters_text",
			},
			{
				at = function(w) return Zone(Part(w, "profit", "head"), Part(w, "profit", "rows")) end,
				title = "profit_list_title",
				text = "profit_list_text",
				mouse = "left",
			},
			{ at = function(w) return Zone(Part(w, "profit", "detail")) end, title = "profit_detail_title", text = "profit_detail_text" },
		},
	})

	Agio.Tour.Register({
		window = "advisor",
		section = "recipes",
		strings = "tour_professions",
		steps = {
			{ at = function(w) return Zone(Part(w, "recipes", "filters")) end, title = "recipes_filters_title", text = "recipes_filters_text" },
			{
				at = function(w) return Zone(Part(w, "recipes", "head"), Part(w, "recipes", "rows")) end,
				title = "recipes_list_title",
				text = "recipes_list_text",
				mouse = "left",
			},
			{ at = function(w) return Zone(Part(w, "recipes", "craft")) end, title = "recipes_craft_title", text = "recipes_craft_text", mouse = "left" },
			{
				at = function(w) return Zone(Part(w, "recipes", "matsBtn"), Part(w, "recipes", "clearBtn")) end,
				title = "recipes_matlist_title",
				text = "recipes_matlist_text",
				mouse = "left",
			},
		},
	})

	Agio.Tour.Register({
		window = "advisor",
		section = "materials",
		strings = "tour_professions",
		steps = {
			{
				at = function(w) return Zone(Part(w, "materials", "total"), Part(w, "materials", "detach")) end,
				title = "materials_total_title",
				text = "materials_total_text",
			},
			{ at = function(w) return Zone(Part(w, "materials", "filters")) end, title = "materials_filters_title", text = "materials_filters_text" },
			{
				at = function(w) return Zone(Part(w, "materials", "head"), Part(w, "materials", "rows")) end,
				title = "materials_rows_title",
				text = "materials_rows_text",
				mouse = "left",
			},
			{ at = function(w) return Zone(Part(w, "materials", "empty")) end, title = "materials_empty_title", text = "materials_empty_text" },
		},
	})

	Agio.Tour.Register({
		window = "advisor",
		section = "alts",
		strings = "tour_professions",
		steps = {
			{ at = function(w) return Zone(Part(w, "alts", "head"), Part(w, "alts", "rows")) end, title = "alts_rows_title", text = "alts_rows_text" },
			{
				at = function(w) return Zone(Part(w, "alts", "follow"), Part(w, "alts", "rows")) end,
				title = "alts_follow_title",
				text = "alts_follow_text",
				mouse = "left",
			},
			{
				at = function(w) return Zone(Part(w, "alts", "kpi"), Part(w, "alts", "kpiSub")) end,
				title = "alts_kpi_title",
				text = "alts_kpi_text",
			},
			{
				at = function(w) return Zone(Part(w, "alts", "detail"), Part(w, "alts", "hint")) end,
				title = "alts_detail_title",
				text = "alts_detail_text",
				mouse = "left",
			},
		},
	})

	Agio.Tour.Register({
		window = "advisor",
		section = "unknown",
		strings = "tour_professions",
		steps = {
			{ at = function(w) return Zone(Part(w, "unknown", "searchAll")) end, title = "unknown_all_title", text = "unknown_all_text", mouse = "left" },
			{
				at = function(w) return Zone(Part(w, "unknown", "search"), Part(w, "unknown", "filters")) end,
				title = "unknown_search_title",
				text = "unknown_search_text",
			},
			{
				at = function(w) return Zone(Part(w, "unknown", "head"), Part(w, "unknown", "rows")) end,
				title = "unknown_rows_title",
				text = "unknown_rows_text",
				mouse = "left",
			},
			{ at = function(w) return Zone(Part(w, "unknown", "empty")) end, title = "unknown_empty_title", text = "unknown_empty_text" },
		},
	})

	Agio.Tour.Register({
		window = "matlist",
		section = "_",
		strings = "tour_professions",
		steps = {
			{ at = function(w) return Zone(Own(w, "titlebar")) end, title = "matlist_window_title", text = "matlist_window_text", mouse = "drag" },
			{ at = function(w) return Zone(Own(w, "rows")) end, title = "matlist_rows_title", text = "matlist_rows_text", mouse = "left" },
			{ at = function(w) return Zone(Own(w, "footer")) end, title = "matlist_status_title", text = "matlist_status_text" },
			{ at = function(w) return Zone(Own(w, "empty")) end, title = "matlist_empty_title", text = "matlist_empty_text" },
		},
	})
end
