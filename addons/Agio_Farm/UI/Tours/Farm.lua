local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): the steps of the Farm widget, in its full and its compact view. The widget
-- registers under one key per view (farm, farmCompact), so both get the same steps. Each step lights the zones that
-- Agio.FarmWidget.TourZones gives for the view the widget is in; a zone the view does not show is skipped by the engine.
-- One tour for the whole widget, from the top down: its controls, its figures, its most valuable loot and its list.

Agio.Strings.Register("tour_farm", {
	controls_title = { es = "Iniciar y pausar", en = "Start and pause" },
	controls_text = {
		es = "Iniciar cuenta tu botín, Pausar lo detiene y Reiniciar lo guarda en Contabilidad.",
		en = "Start counts your loot, Pause stops it and Reset saves it to Accounting.",
	},
	figures_title = { es = "Oro por hora", en = "Gold per hour" },
	figures_text = {
		es = "Mira tu oro por hora, con monedas y botín valorados al precio de Configuración > Farm.",
		en = "See your gold per hour, with coins and loot valued at the price in Configuration > Farming.",
	},
	priciest_title = { es = "Botín más valioso", en = "Most valuable loot" },
	priciest_text = {
		es = "Ve de un vistazo tu mejor objeto y recibe un aviso al recoger algo que supere tu umbral.",
		en = "Your best item shows at a glance, and you get an alert when you loot something above your threshold.",
	},
	list_title = { es = "Botín reciente", en = "Recent loot" },
	list_text = {
		es = "Repasa lo último que recogiste, lo más nuevo primero.",
		en = "Review your latest loot, newest first.",
	},
})

--- The step's `at`: the shown frames of one zone of the widget, or nil when none is shown (the engine skips the step).
---@param zone string the zone name of Agio.FarmWidget.TourZones
---@return fun(window: table|nil): table|nil
local function Zone(zone)
	return function(window)
		local widget = Agio.FarmWidget
		local zones = widget and widget.TourZones and widget.TourZones(window) or nil
		local frames = zones and zones[zone] or nil
		if not frames then
			return nil
		end
		local shown = {}
		for _, f in ipairs(frames) do
			if type(f) == "table" and f.IsShown and f:IsShown() then
				shown[#shown + 1] = f
			end
		end
		if #shown == 0 then
			return nil
		end
		return shown
	end
end

local STEPS = {
	{ at = Zone("controls"), title = "controls_title", text = "controls_text", mouse = "left" },
	{ at = Zone("figures"), title = "figures_title", text = "figures_text" },
	{ at = Zone("priciest"), title = "priciest_title", text = "priciest_text" },
	{ at = Zone("list"), title = "list_title", text = "list_text" },
}

Agio.Tour.Register({ window = "farm", section = "_", strings = "tour_farm", steps = STEPS })
Agio.Tour.Register({ window = "farmCompact", section = "_", strings = "tour_farm", steps = STEPS })
Agio.Tour.ShareState("farmCompact", "farm")
