local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): the steps of the Sniper section of the Auction House, one tour from the top
-- of the window down, the main things only. The zones are the frames SniperView publishes (SniperView.TourZone); a step
-- never clicks, selects, scans or buys.

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("tour_sniper", {
		start_title = { es = "Empezar a buscar", en = "Start searching" },
		start_text = {
			es = "Pulsa Iniciar Sniper y la lista se llena sola con los deals por debajo del mercado.",
			en = "Press Start Sniper and the list fills itself with deals below the market.",
		},
		limits_title = { es = "Límites de precio", en = "Price limits" },
		limits_text = {
			es = "Fija lo máximo que pagas frente al mercado; Oferta máx. oculta lo que tiene más ofertas baratas que ese tope.",
			en = "Set the most you pay against the market; Max offers hides items with more cheap offers than that number.",
		},
		categories_title = { es = "Qué escanear", en = "What to scan" },
		categories_text = {
			es = "Marca lo que quieres vigilar: el Sniper solo busca en esas categorías, subcategorías y clases de BiS.",
			en = "Tick what you want to watch: the Sniper only searches those categories, subcategories and BiS classes.",
		},
		results_title = { es = "Resultados", en = "Results" },
		results_text = {
			es = "Despliega un objeto para ver sus subastas y quién las vende; compra solo la que elijas, si aún deja ganancia.",
			en = "Open an item to see its auctions and who sells them; buy only the one you pick, if it still leaves a profit.",
		},
		summary_title = { es = "Mejor deal", en = "Best deal" },
		summary_text = {
			es = "Empieza por el mejor deal: el lote que más barato queda frente a su precio de mercado.",
			en = "Start with the best deal: the lot that comes out cheapest against its market price.",
		},
		reference_title = { es = "Precio de referencia", en = "Reference price" },
		reference_text = {
			es = "La ganancia usa el precio de mercado o el de las ofertas rivales si es menor; con pocos Full Scan, imprecisa.",
			en = "Profit uses the market price or the lower offer price you compete with; few Full Scans make it imprecise.",
		},
	})
end

--- The live frames of one zone of the Sniper view, or nil while the view is not built or the zone is not shown.
local function Zone(name)
	local view = Agio.UI and Agio.UI.SniperView
	if not view or not view.TourZone then
		return nil
	end
	return view.TourZone(name)
end

local function Reveal(name)
	local view = Agio.UI and Agio.UI.SniperView
	if view and view.TourReveal then
		view.TourReveal(name)
	end
end

if Agio.Tour and Agio.Tour.Register then
	Agio.Tour.Register({
		window = "ah",
		section = "sniper",
		strings = "tour_sniper",
		steps = {
			{ mouse = "left", at = function() return Zone("start") end, title = "start_title", text = "start_text" },
			{ mouse = "left", at = function() return Zone("limits") end, title = "limits_title", text = "limits_text" },
			{ mouse = "left", at = function() return Zone("categories") end, title = "categories_title", text = "categories_text" },
			{ mouse = "left", at = function() return Zone("results") end, title = "results_title", text = "results_text" },
			{ at = function() return Zone("summary") end, title = "summary_title", text = "summary_text" },
			{
				at = function() return Zone("reference") end,
				title = "reference_title",
				text = "reference_text",
				reveal = function() Reveal("reference") end,
			},
		},
	})
end
