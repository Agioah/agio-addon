local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): the main things of each page of the configuration window. One tour per page
-- (the section is the page key), 3 to 4 steps, the last one the Save and Cancel bar. A step reads the window's zones through
-- ConfigWindow.GetZone (a section by its title key, or the rows by the preference keys they edit), so a page that is not on
-- screen or whose module is off has no zone and its tour does not start.

local STRINGS = "tour_config"

local function Window()
	return Agio.UI and Agio.UI.ConfigWindow or nil
end

-- The look preferences are read from the theme (Agio.Theme.LookPicker.Keys), never named here: the theme owns them.
local function LookRows()
	return Agio.Theme.LookPicker.Keys()
end

-- The zone of a page, lit by the step. `zone` is { section = titleKey } or { rows = { prefKey, ... } }, where rows may be a
-- function that returns the keys (read when the step is shown).
local function Resolve(zone)
	if type(zone.rows) == "function" then
		return { rows = zone.rows() }
	end
	return zone
end

local function ZoneAt(page, zone)
	return function()
		local cw = Window()
		if not cw then return nil end
		return cw.GetZone(page, Resolve(zone))
	end
end

local function ZoneReveal(page, zone)
	return function()
		local cw = Window()
		if cw then cw.RevealZone(page, Resolve(zone)) end
	end
end

-- The footer bar (Save and Cancel) of a page with settings: its one-line step, the last of the tour.
local function BarAt(page)
	return function()
		local cw = Window()
		if not cw then return nil end
		return cw.GetActionBar(page)
	end
end

-- A step of a page: its id names the two texts (`<page>_<id>_title`, `<page>_<id>_text`).
local function Step(page, id, zone, mouse)
	return {
		at = ZoneAt(page, zone),
		reveal = ZoneReveal(page, zone),
		title = page .. "_" .. id .. "_title",
		text = page .. "_" .. id .. "_text",
		mouse = mouse,
	}
end

local function BarStep(page)
	return {
		at = BarAt(page),
		title = "config_bar_title",
		text = "config_bar_text",
	}
end

local function Register(page, steps)
	Agio.Tour.Register({ window = "config", section = page, strings = STRINGS, steps = steps })
end

local TOOLTIP_LINE_KEYS = { "tooltipLineOrder", "tooltipShowTypical", "tooltipShowLowest", "tooltipShowDemand",
	"tooltipShowStock", "tooltipShowMarketStock", "tooltipShowVendorSell", "tooltipShowDisenchant" }

Register("ui", {
	Step("ui", "look", { rows = LookRows }),
	Step("ui", "colors", { rows = { "uiFontOffset", "uiTransparency", "uiTransparencyPct" } }),
	Step("ui", "language", { rows = { "uiLanguage" } }),
	BarStep("ui"),
})

Register("toasts", {
	Step("toasts", "alerts", { rows = { "uiToastsEnabled", "uiToastShowInfo", "uiToastShowSuccess", "uiToastShowWarn", "uiToastShowError" } }),
	Step("toasts", "where", { section = "cfg_sec_toasts" }, "drag"),
	BarStep("toasts"),
})

Register("game", {
	Step("game", "loot", { rows = { "fastLootEnabled" } }),
	Step("game", "finder", { section = "cfg_sec_game_finder" }),
	BarStep("game"),
})

Register("ah", {
	Step("ah", "confirm", { rows = { "ahAskMode", "ahGoblinMode" } }),
	Step("ah", "price", { rows = { "safeBuyMaxPctMarket" } }),
	Step("ah", "columns", { section = "cfg_sec_columns" }),
	BarStep("ah"),
})

Register("mail", {
	Step("mail", "rest", { rows = { "mailAutoRefreshOver50" } }),
	Step("mail", "alts", { section = "cfg_sec_mail_alts" }),
	Step("mail", "ignored", { section = "cfg_sec_mail_ignored" }),
	BarStep("mail"),
})

Register("prof", {
	Step("prof", "fee", { rows = { "profHubAHFeePct", "profHubMinDataAgeDays" } }),
	Step("prof", "columns", { section = "cfg_sec_columns" }),
	BarStep("prof"),
})

Register("deals", {
	Step("deals", "directions", { rows = { "dealsDirections" } }),
	Step("deals", "open", { rows = { "dealsOpenDirection", "dealsOpenKind" } }),
	Step("deals", "sales", { rows = { "dealsOnlyWithSales" } }),
	BarStep("deals"),
})

Register("accounting", {
	Step("accounting", "columns", { rows = { "accColumns", "accColumnOrder", "accColumnAlign" } }),
	Step("accounting", "window", { section = "cfg_sec_window" }),
	BarStep("accounting"),
})

Register("farm", {
	Step("farm", "value", { rows = { "farmValueMode" } }),
	Step("farm", "alert", { section = "cfg_sec_farm_alert" }),
	Step("farm", "window", { rows = { "farmWindowAlpha" } }),
	BarStep("farm"),
})

Register("data", {
	Step("data", "inventory", { rows = { "inventorySources" } }),
	Step("data", "retention", { section = "cfg_sec_retention" }),
	Step("data", "disenchant", { section = "cfg_dis_title" }),
	BarStep("data"),
})

-- The About page holds no preference: no Save and Cancel bar.
Register("about", {
	Step("about", "welcome", { section = "cfg_about_welcome_sec" }),
	Step("about", "report", { section = "cfg_about_help_sec" }),
	Step("about", "reset", { section = "cfg_about_start_sec" }),
})

Register("tooltips", {
	Step("tooltips", "lines", { rows = TOOLTIP_LINE_KEYS }, "drag"),
	Step("tooltips", "order", { section = "cfg_tt_lines_title" }),
	BarStep("tooltips"),
})

Agio.Strings.Register("tour_config", {
	config_bar_title = { es = "Guardar y cancelar", en = "Save and cancel" },
	config_bar_text = {
		es = "Guardar conserva los cambios; Cancelar vuelve a como estaban al abrir la ventana.",
		en = "Save keeps your changes; Cancel goes back to how they were when you opened the window.",
	},

	ui_look_title = { es = "Tu aspecto", en = "Your look" },
	ui_look_text = {
		es = "Elige la skin, el color de acento y la barra de navegación: cada cambio se ve al instante.",
		en = "Pick the skin, the accent colour and the navigation bar: every change shows at once.",
	},
	ui_colors_title = { es = "Texto y fondo", en = "Text and background" },
	ui_colors_text = {
		es = "Agranda el texto o deja ver el juego a través de las ventanas.",
		en = "Enlarge the text or let the game show through the windows.",
	},
	ui_language_title = { es = "Idioma", en = "Language" },
	ui_language_text = {
		es = "Elige el idioma de Agio; Automático usa el de tu juego.",
		en = "Pick Agio's language; Automatic uses your game's.",
	},

	toasts_alerts_title = { es = "Avisos en pantalla", en = "On-screen alerts" },
	toasts_alerts_text = {
		es = "Decide si Agio te avisa en pantalla y qué tipos de aviso ves.",
		en = "Decide whether Agio alerts you on screen and which kinds of alert you see.",
	},
	toasts_where_title = { es = "Dónde aparecen", en = "Where they appear" },
	toasts_where_text = {
		es = "Pulsa Mover, arrastra los avisos a donde quieras y pulsa Mover otra vez.",
		en = "Press Move, drag the alerts wherever you like, then press Move again.",
	},

	game_loot_title = { es = "Saqueo rápido", en = "Fast loot" },
	game_loot_text = {
		es = "Recoge todo el botín a la vez, sin abrir la ventana de botín.",
		en = "Picks up all the loot at once, without opening the loot window.",
	},
	game_finder_title = { es = "Buscador de objetos", en = "Item finder" },
	game_finder_text = {
		es = "Encuentra en qué personaje y lugar está cada objeto que tienes, con un atajo.",
		en = "Find which character and place holds each item you own, with a shortcut.",
	},

	ah_confirm_title = { es = "Antes de comprar", en = "Before buying" },
	ah_confirm_text = {
		es = "Preguntar muestra una ventana antes de cada compra; Rápido confirma con un segundo clic, sin ventana.",
		en = "Ask shows a window before every purchase; Quick confirms with a second click and no window.",
	},
	ah_price_title = { es = "Precio muy alto", en = "Very high price" },
	ah_price_text = {
		es = "Te avisa antes de comprar si el precio supera este porcentaje del normal.",
		en = "Warns you before buying when the price is above this share of the normal price.",
	},
	ah_columns_title = { es = "Columnas", en = "Columns" },
	ah_columns_text = {
		es = "Ves solo las columnas que te sirven, en el orden y la alineación que prefieras.",
		en = "Show only the columns you need, in the order and alignment you prefer.",
	},

	mail_rest_title = { es = "Traer el resto", en = "Fetch the rest" },
	mail_rest_text = {
		es = "Si tienes más de 50 cartas, Agio trae las siguientes sin que las pidas tú.",
		en = "With more than 50 letters, Agio fetches the next ones for you.",
	},
	mail_alts_title = { es = "Alts", en = "Alts" },
	mail_alts_text = {
		es = "Elige el alt que recibe lo que ninguna regla envía a otro alt.",
		en = "Pick the alt that receives whatever no rule sends to another alt.",
	},
	mail_ignored_title = { es = "Sugerencias ignoradas", en = "Ignored suggestions" },
	mail_ignored_text = {
		es = "Vuelve a ver una sugerencia que ignoraste, con Restaurar.",
		en = "Bring back a suggestion you ignored, with Restore.",
	},

	prof_fee_title = { es = "Comisión y antigüedad", en = "Fee and age" },
	prof_fee_text = {
		es = "Fija la comisión de la casa y la antigüedad máxima de los precios que usa Agio.",
		en = "Sets the house fee and the oldest prices Agio will use.",
	},
	prof_columns_title = { es = "Columnas del asesor", en = "Advisor columns" },
	prof_columns_text = {
		es = "Elige qué columnas ves en el asesor, su orden y su alineación.",
		en = "Pick which advisor columns you see, their order and alignment.",
	},

	deals_directions_title = { es = "Direcciones", en = "Directions" },
	deals_directions_text = {
		es = "Apaga las direcciones que no quieras ver; siempre queda al menos una.",
		en = "Turn off the directions you do not want; at least one always stays on.",
	},
	deals_open_title = { es = "Al abrir", en = "On open" },
	deals_open_text = {
		es = "Elige la dirección y el tipo de objetos que ves primero al abrir Deals.",
		en = "Pick the direction and item type you see first when Deals opens.",
	},
	deals_sales_title = { es = "Solo con ventas", en = "Only with sales" },
	deals_sales_text = {
		es = "Oculta los objetos que no se venden en la casa de destino.",
		en = "Hides the items that do not sell in the destination house.",
	},

	accounting_columns_title = { es = "Columnas por objeto", en = "By-item columns" },
	accounting_columns_text = {
		es = "Elige qué columnas ves en la tabla por objeto, su orden y su alineación.",
		en = "Pick which columns you see in the by-item table, their order and alignment.",
	},
	accounting_window_title = { es = "Ventana", en = "Window" },
	accounting_window_text = {
		es = "Vuelve la ventana de Contabilidad a su posición y tamaño originales.",
		en = "Puts the Accounting window back to its original position and size.",
	},

	farm_value_title = { es = "Valor del botín", en = "Loot value" },
	farm_value_text = {
		es = "Mejor usa el más alto entre subasta, desencantar y vendedor para valorar el botín.",
		en = "Best uses the highest of auction, disenchant and vendor values for the loot.",
	},
	farm_alert_title = { es = "Aviso de botín", en = "Loot alert" },
	farm_alert_text = {
		es = "Te avisa al recoger algo que supere tu umbral, con sonido y animación.",
		en = "Alerts you when you pick up something above your threshold, with sound and motion.",
	},
	farm_window_title = { es = "Transparencia", en = "Transparency" },
	farm_window_text = {
		es = "Hazla más transparente para ver el juego detrás del widget de Farm.",
		en = "Make it more transparent to see the game behind the Farm widget.",
	},

	data_inventory_title = { es = "Inventario", en = "Inventory" },
	data_inventory_text = {
		es = "Decide de dónde cuenta Agio lo que tienes: bolsas, banco, buzón y subastas.",
		en = "Decide where Agio counts what you own: bags, bank, mailbox and auctions.",
	},
	data_retention_title = { es = "Conservación de datos", en = "Data retention" },
	data_retention_text = {
		es = "Define cuánto guardan los movimientos; acortarlo borra los antiguos al entrar.",
		en = "Sets how long movements are kept; shortening it deletes older ones at login.",
	},
	data_disenchant_title = { es = "Desencantar", en = "Disenchant" },
	data_disenchant_text = {
		es = "Borra lo que Agio aprendió de los desencantes; las tablas de referencia se quedan.",
		en = "Clears what Agio learned from disenchants; the reference tables stay.",
	},

	about_welcome_title = { es = "Bienvenida", en = "Welcome" },
	about_welcome_text = {
		es = "Repasa los pasos de la configuración inicial cuando quieras.",
		en = "Go through the first-time setup again whenever you like.",
	},
	about_report_title = { es = "Reportar un error", en = "Report an error" },
	about_report_text = {
		es = "Abre un texto con la versión y los últimos errores, listo para copiar.",
		en = "Opens a text with the version and the latest errors, ready to copy.",
	},
	about_reset_title = { es = "Empezar de cero", en = "Start over" },
	about_reset_text = {
		es = "Vuelve todas las opciones a su valor original; pide confirmación antes.",
		en = "Puts every option back to its original value; it asks first.",
	},

	tooltips_lines_title = { es = "Líneas del tooltip", en = "Tooltip lines" },
	tooltips_lines_text = {
		es = "Marca las líneas que ves en el tooltip y arrástralas para cambiar su orden.",
		en = "Tick the lines you see in the tooltip and drag them to change their order.",
	},
	tooltips_order_title = { es = "Orden original", en = "Original order" },
	tooltips_order_text = {
		es = "Vuelve las líneas a su orden y visibilidad originales con un clic.",
		en = "Puts the lines back to their original order and visibility in one click.",
	},
})
