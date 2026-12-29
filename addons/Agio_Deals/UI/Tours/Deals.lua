local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): one tour of the Deals window, read from the top down. The zones are read live
-- from Agio.UI.DealsWindow.TourParts when a step shows; a zone that is hidden or not built is left out, and a step with no
-- zone left is skipped. A step never clicks, selects, searches, ignores or refreshes anything: the mouse hints only draw
-- the button that the player presses.

local TOUR = "tour_deals"

Agio.Strings.Register(TOUR, {
	route_title = { es = "Ruta y precios", en = "Route and prices" },
	route_text = {
		es = "Compra en una casa y vende en la otra: elige la ruta para ver sus objetos y sus ganancias.",
		en = "Buy in one house and sell in the other: pick the route to see its items and profits.",
	},
	sections_title = { es = "Tipos y búsqueda", en = "Types and search" },
	sections_text = {
		es = "Ve solo materiales, equipo o el resto; busca por nombre y actualiza sus precios con el botón de al lado.",
		en = "See only trade goods, gear or the rest, search by name, and refresh the prices with the button beside it.",
	},
	columns_title = { es = "Lee las columnas", en = "Read the columns" },
	columns_text = {
		es = "Mira cuánto ganas por unidad, ya descontada la comisión; VENTAS y VISTO indican demanda y antigüedad.",
		en = "Check what you make per unit after the cut; SALES and SEEN show demand and age.",
	},
	detail_title = { es = "Detalle del objeto", en = "Item detail" },
	detail_text = {
		es = "Clic en una fila para ver su detalle; Buscar en la Subasta la lleva a la casa abierta.",
		en = "Click a row to see its detail; Search in the Auction House brings it up in the open house.",
	},
	ignore_title = { es = "Ocultar objetos", en = "Hide items" },
	ignore_text = {
		es = "Oculta lo que no te sirve con el icono de cada fila; el de la cabecera muestra los ocultos.",
		en = "Hide what you do not need with each row's icon; the one in the header shows the hidden items.",
	},
	empty_title = { es = "Sin precios", en = "No prices" },
	empty_text = {
		es = "Haz un Full Scan en las dos casas y verás aquí sus ganancias.",
		en = "Run a Full Scan in both auction houses and the profits show up here.",
	},
})

-- The live parts of the window (an empty table while the window is not built).
local function Parts()
	local UI = Agio.UI and Agio.UI.DealsWindow
	return UI and UI.TourParts and UI.TourParts() or {}
end

-- The frame when it is built and visible (it and every parent are shown), nil otherwise.
local function Shown(f)
	local cur = f
	while cur do
		if not (cur.IsShown and cur:IsShown()) then
			return nil
		end
		cur = cur.GetParent and cur:GetParent() or nil
	end
	return f
end

-- The shown frames of the named parts (see TourParts), as a list; nil when none is shown.
local function Zones(...)
	local names = { ... }
	return function()
		local parts = Parts()
		local out = {}
		for _, name in ipairs(names) do
			local f = Shown(parts[name])
			if f then
				out[#out + 1] = f
			end
		end
		if #out == 0 then
			return nil
		end
		return out
	end
end

-- The ignore zones: the header's toggle and the ignore icon of the first row on screen (the ignored view shows Restore
-- instead of the icon, so that row is skipped then). A list of the shown ones; nil when none is shown.
local function IgnoreZones()
	local parts = Parts()
	local out = {}
	local header = Shown(parts.ignore)
	if header then
		out[#out + 1] = header
	end
	for _, rf in ipairs(parts.rows or {}) do
		local icon = rf._ignoreBtn
		if Shown(rf) and Shown(icon) then
			out[#out + 1] = icon
			break
		end
	end
	if #out == 0 then
		return nil
	end
	return out
end

Agio.Tour.Register({
	window = "deals",
	section = "_",
	strings = TOUR,
	steps = {
		{ at = Zones("route"), title = "route_title", text = "route_text" },
		{ at = Zones("sections", "search", "refresh"), title = "sections_title", text = "sections_text" },
		{ at = Zones("columns"), title = "columns_title", text = "columns_text" },
		{ at = Zones("detail"), title = "detail_title", text = "detail_text", mouse = "left" },
		{ at = IgnoreZones, title = "ignore_title", text = "ignore_text", mouse = "left" },
		{ at = Zones("empty"), title = "empty_title", text = "empty_text" },
	},
})
