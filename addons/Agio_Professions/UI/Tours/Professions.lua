local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): one tour per section of the professions window (recipes, materials, missing,
-- alts) and one for the floating material list. Each tour reads frames from `tourParts`, never clicks, selects, searches,
-- buys or writes. Texts are in Agio.Strings namespace "tour_professions": titles <= 3 words, one sentence <= 110 chars,
-- neutral Spanish ("tú") and English.

local TEXTS = {
	-- Professions window: Recipes (advisor, section "recipes") -----------------
	recipes_header_title = { es = "Profesión y ajustes", en = "Profession and settings" },
	recipes_header_text = {
		es = "Cambia de profesión aquí; el engranaje fija la comisión y la antigüedad de precios.",
		en = "Switch profession here; the gear sets the house cut and maximum price age.",
	},
	recipes_filters_title = { es = "Buscar y filtrar", en = "Search and filter" },
	recipes_filters_text = {
		es = "Busca recetas, abre Filtros o pulsa Buscar recetas que faltan.",
		en = "Search recipes, open Filters or press Search missing recipes.",
	},
	recipes_list_title = { es = "Recetas y materiales", en = "Recipes and materials" },
	recipes_list_text = {
		es = "Haz clic en una receta para ver sus materiales y sub-recetas inline.",
		en = "Click a recipe to expand its materials and sub-recipes inline.",
	},
	recipes_queue_title = { es = "Añadir a cola", en = "Add to queue" },
	recipes_queue_text = {
		es = "Usa −, +, el número o Max N para añadir recetas con los materiales de tus bolsas.",
		en = "Use −, +, the number or Max N to queue recipes from your bag materials.",
	},
	recipes_aside_title = { es = "Cola de fabricación", en = "Craft queue" },
	recipes_aside_text = {
		es = "«Fabricar todos» gasta tus materiales, «Fabricar siguiente» hace una; abre Materiales o vacía la cola.",
		en = "Craft all makes as many as you have materials for, Craft next makes one; open Materials or clear the queue.",
	},

	-- Professions window: Materials (section "materials") ----------------------
	materials_total_title = { es = "Te falta comprar", en = "Left to buy" },
	materials_total_text = {
		es = "Resta lo que llevas en tus bolsas para la cola; Despegar abre la ventana flotante.",
		en = "Subtracts your bag stock for the queue; Detach opens the floating window.",
	},
	materials_filters_title = { es = "Filtros", en = "Filters" },
	materials_filters_text = {
		es = "Oculta los orígenes que no quieres ver: AH, NPC o Craft.",
		en = "Hide the sources you do not want to see: AH, NPC or Craft.",
	},
	materials_rows_title = { es = "Buscar materiales", en = "Search materials" },
	materials_rows_text = {
		es = "Las filas cubiertas dicen Completo sin costo; haz clic en una AH para buscarla.",
		en = "Covered rows show Complete with no cost; click an AH row to search it.",
	},
	materials_empty_title = { es = "Cola vacía", en = "Empty queue" },
	materials_empty_text = {
		es = "Con la cola vacía no hay nada que comprar: añade recetas en Recetas.",
		en = "With an empty queue there is nothing to buy: add recipes in Recipes.",
	},

	-- Professions window: Missing recipes (section "missing") ------------------
	missing_all_title = { es = "Buscar todas", en = "Search all" },
	missing_all_text = {
		es = "Busca todas las recetas comerciables de la profesión abierta en la subasta.",
		en = "Search every tradeable recipe of the open profession on the Auction House.",
	},
	missing_search_title = { es = "Buscar", en = "Search" },
	missing_search_text = {
		es = "Encuentra una receta que te falta por nombre; solo salen las que se venden en subasta.",
		en = "Find a missing recipe by name; only the ones sold on the AH are listed.",
	},
	missing_rows_title = { es = "Recetas que faltan", en = "Missing recipes" },
	missing_rows_text = {
		es = "Haz clic en Buscar para ver la oferta de la receta en la subasta.",
		en = "Click Search to see the recipe's offer on the Auction House.",
	},
	missing_empty_title = { es = "Sin profesión", en = "No profession" },
	missing_empty_text = {
		es = "Sin profesión abierta, te pide abrir una para ver sus recetas que faltan.",
		en = "With no profession open, it asks you to open one to see missing recipes.",
	},

	-- Professions window: Cooldowns (section "alts") ---------------------------
	alts_rows_title = { es = "Personajes", en = "Characters" },
	alts_rows_text = {
		es = "Una fila por personaje con profesión; Lista indica que puede fabricar ya.",
		en = "One row per character with a profession; Ready means it can craft now.",
	},
	alts_follow_title = { es = "Seguir", en = "Follow" },
	alts_follow_text = {
		es = "Marca Seguir en los personajes que quieres contar en el resumen.",
		en = "Tick Follow on the characters you want counted in the summary.",
	},
	alts_kpi_title = { es = "Listos", en = "Ready" },
	alts_kpi_text = {
		es = "Cuenta los personajes listos y debajo muestra cuántos sigues del total.",
		en = "Counts characters with a ready cooldown and how many you follow.",
	},
	alts_detail_title = { es = "Detalle", en = "Detail" },
	alts_detail_text = {
		es = "Haz clic en un personaje para ver su clase, profesiones y reutilización.",
		en = "Click a character to see its class, professions and cooldown.",
	},

	-- Material list (floating window "matlist") --------------------------------
	matlist_window_title = { es = "Ventana flotante", en = "Floating window" },
	matlist_window_text = {
		es = "Se queda abierta al cerrar profesiones; arrástrala para moverla.",
		en = "It stays open when professions close; drag it to move it.",
	},
	matlist_rows_title = { es = "Materiales a comprar", en = "Materials to buy" },
	matlist_rows_text = {
		es = "Lo que falta baja solo al comprar; la lupa busca y el clic derecho tacha.",
		en = "What is missing goes down as you buy; the lens searches and right-click strikes out.",
	},
	matlist_status_title = { es = "Te falta comprar", en = "Left to buy" },
	matlist_status_text = {
		es = "Abajo ves el costo total de lo que aún te falta comprar para la cola.",
		en = "At the bottom you see the total cost left to buy for the queue.",
	},
	matlist_empty_title = { es = "Lista vacía", en = "Empty list" },
	matlist_empty_text = {
		es = "Con la cola vacía, añade recetas en Profesiones > Recetas para llenarla.",
		en = "With an empty queue, add recipes in Professions > Recipes to fill it.",
	},
}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("tour_professions", TEXTS)
end

---@param window table|nil
---@param section string
---@param name string
---@return table|nil
local function Part(window, section, name)
	local parts = type(window) == "table" and window.tourParts or nil
	local zone = type(parts) == "table" and parts[section] or nil
	return type(zone) == "table" and zone[name] or nil
end

---@param window table|nil
---@param name string
---@return table|nil
local function Own(window, name)
	local parts = type(window) == "table" and window.tourParts or nil
	return type(parts) == "table" and parts[name] or nil
end

---@param ... table|nil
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
		section = "recipes",
		strings = "tour_professions",
		steps = {
			{
				at = function(w) return Zone(Part(w, "recipes", "picker"), Part(w, "recipes", "gear")) end,
				title = "recipes_header_title",
				text = "recipes_header_text",
			},
			{
				at = function(w) return Zone(Part(w, "recipes", "search"), Part(w, "recipes", "filters"), Part(w, "recipes", "missingBtn"), Part(w, "recipes", "reload")) end,
				title = "recipes_filters_title",
				text = "recipes_filters_text",
			},
			{
				at = function(w) return Zone(Part(w, "recipes", "head"), Part(w, "recipes", "rows")) end,
				title = "recipes_list_title",
				text = "recipes_list_text",
				mouse = "left",
			},
			{
				at = function(w) return Zone(Part(w, "recipes", "queueCol")) end,
				title = "recipes_queue_title",
				text = "recipes_queue_text",
				mouse = "left",
			},
			{
				at = function(w) return Zone(Part(w, "recipes", "craftAll"), Part(w, "recipes", "craft"), Part(w, "recipes", "matsBtn"), Part(w, "recipes", "clearBtn"), Part(w, "recipes", "detail")) end,
				title = "recipes_aside_title",
				text = "recipes_aside_text",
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
			{
				at = function(w) return Zone(Part(w, "materials", "filters")) end,
				title = "materials_filters_title",
				text = "materials_filters_text",
			},
			{
				at = function(w) return Zone(Part(w, "materials", "head"), Part(w, "materials", "rows")) end,
				title = "materials_rows_title",
				text = "materials_rows_text",
				mouse = "left",
			},
			{
				at = function(w) return Zone(Part(w, "materials", "empty")) end,
				title = "materials_empty_title",
				text = "materials_empty_text",
			},
		},
	})

	Agio.Tour.Register({
		window = "advisor",
		section = "missing",
		strings = "tour_professions",
		steps = {
			{
				at = function(w) return Zone(Part(w, "missing", "allBtn") or Part(w, "missing", "searchAll")) end,
				title = "missing_all_title",
				text = "missing_all_text",
				mouse = "left",
			},
			{
				at = function(w) return Zone(Part(w, "missing", "search")) end,
				title = "missing_search_title",
				text = "missing_search_text",
			},
			{
				at = function(w) return Zone(Part(w, "missing", "head"), Part(w, "missing", "rows")) end,
				title = "missing_rows_title",
				text = "missing_rows_text",
				mouse = "left",
			},
			{
				at = function(w) return Zone(Part(w, "missing", "empty")) end,
				title = "missing_empty_title",
				text = "missing_empty_text",
			},
		},
	})

	Agio.Tour.Register({
		window = "advisor",
		section = "alts",
		strings = "tour_professions",
		steps = {
			{
				at = function(w) return Zone(Part(w, "alts", "head"), Part(w, "alts", "rows")) end,
				title = "alts_rows_title",
				text = "alts_rows_text",
			},
			{
				at = function(w) return Zone(Part(w, "alts", "follow")) end,
				title = "alts_follow_title",
				text = "alts_follow_text",
				mouse = "left",
			},
			{
				at = function(w) return Zone(Part(w, "alts", "kpi")) end,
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
		window = "matlist",
		section = "_",
		strings = "tour_professions",
		steps = {
			{
				at = function(w) return Zone(Own(w, "window") or Own(w, "titlebar")) end,
				title = "matlist_window_title",
				text = "matlist_window_text",
			},
			{
				at = function(w) return Zone(Own(w, "rows")) end,
				title = "matlist_rows_title",
				text = "matlist_rows_text",
				mouse = "left",
			},
			{
				at = function(w) return Zone(Own(w, "status") or Own(w, "footer")) end,
				title = "matlist_status_title",
				text = "matlist_status_text",
			},
			{
				at = function(w) return Zone(Own(w, "empty")) end,
				title = "matlist_empty_title",
				text = "matlist_empty_text",
			},
		},
	})
end
