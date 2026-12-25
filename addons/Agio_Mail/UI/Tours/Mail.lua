local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour of the mailbox window (core UI/Tour.lua): one tour per section, open (Buzón), send (Envío) and alts (Alts).
-- Each tour walks its section zone by zone, from the top as the eye reads it, and explains how the mailbox works in the
-- order a player meets it. The window publishes the frames of each zone as window.tourParts (UI/MailPanel.lua). A zone with
-- no frame on screen returns nil and the engine skips its step. The steps only read: none of them clicks, selects,
-- searches, sends or writes.

local TOUR = "tour_mail"

-- The frames of a zone that are on screen now, or nil when none is.
---@param window table|nil the mail window frame
---@param zone string the zone's key in window.tourParts
---@return table|nil
local function Shown(window, zone)
	local parts = window and window.tourParts or nil
	local frames = parts and parts[zone] or nil
	if type(frames) ~= "table" then
		return nil
	end
	local out = {}
	for _, frame in ipairs(frames) do
		if frame and frame:IsVisible() then
			out[#out + 1] = frame
		end
	end
	return out[1] and out or nil
end

-- A step of the tour: the zone it lights and the keys of its title and text (`<key>_title`, `<key>_text`). mouse is the
-- button a real action of the zone uses ("left", "middle", "right" or "drag"), or nil.
---@param zone string
---@param key string
---@param mouse string|nil
---@return AgioTourStep
local function Step(zone, key, mouse)
	return {
		at = function(window)
			return Shown(window, zone)
		end,
		title = key .. "_title",
		text = key .. "_text",
		mouse = mouse,
	}
end

if not (Agio.Strings and Agio.Strings.Register) then
	Agio.Log("error", "mail", "tour.noStrings", "The mail tour needs the core string registry (Agio.Strings)")
	return
end

if not (Agio.Tour and Agio.Tour.Register) then
	Agio.Log("error", "mail", "tour.noEngine", "The mail tour needs the core tour engine (Agio.Tour)")
	return
end

Agio.Strings.Register(TOUR, {
	-- Buzón, from the top
	open_collect_title = { es = "Recoger", en = "Collect" },
	open_collect_text = {
		es = "Todo recoge oro y objetos de cada correo, salvo lo contra reembolso o lo que no cabe; Oro solo dinero.",
		en = "All takes each mail's gold and items, except cash on delivery and what does not fit; Gold takes only money.",
	},
	open_filters_title = { es = "Buscar e Historial", en = "Search and History" },
	open_filters_text = {
		es = "Busca un objeto entre tus correos; Historial guarda 7 días lo que vaciaste, con su texto.",
		en = "Search for an item across your mail; History keeps what you emptied for 7 days, with its text.",
	},
	open_list_title = { es = "Abrir un correo", en = "Open a mail" },
	open_list_text = {
		es = "Pulsa un correo para ver su oro y objetos; clic derecho toma solo un objeto.",
		en = "Click a mail to see its gold and items; right click takes just one item.",
	},
	open_expiring_title = { es = "Correo por vencer", en = "Expiring mail" },
	open_expiring_text = {
		es = "Te avisa del correo de tus alts que vence en 7 días, el más urgente primero.",
		en = "Warns you about your alts' mail expiring within 7 days, most urgent first.",
	},

	-- Envío, from the top
	send_items_title = { es = "Elegir objetos", en = "Pick items" },
	send_items_text = {
		es = "Marca lo que quieres enviar de tus bolsas, o búscalo por su nombre.",
		en = "Tick what you want to send from your bags, or search for it by name.",
	},
	send_mode_title = { es = "Modo de envío", en = "Send mode" },
	send_mode_text = {
		es = "Lo marcado manda tu selección; Enviar todo (no ignorado) manda lo que no ocultaste.",
		en = "Send ticked sends your selection; Send all (non-ignored) sends what you did not hide.",
	},
	send_go_title = { es = "Oro y Enviar", en = "Gold and Send" },
	send_go_text = {
		es = "Suma oro si quieres y pulsa Enviar: sale al momento, sin pedir confirmación.",
		en = "Add gold if you like and press Send: it leaves at once, with no confirmation.",
	},
	send_recipient_title = { es = "Elegir destinatario", en = "Pick a recipient" },
	send_recipient_text = {
		es = "Escribe dos letras y elige de la lista, o abre Contactos con tus alts, amigos y recientes.",
		en = "Type two letters and pick from the list, or open Contacts for your alts, friends and recent players.",
	},

	-- Alts, from the top: what an alt is, what it receives, what Agio proposes, and that nothing leaves before Enviar
	alts_list_title = { es = "Tus alts", en = "Your alts" },
	alts_list_text = {
		es = "Tus otros personajes, que Agio conoce cuando entras con ellos. Elige uno para ver lo que recibe; con un solo personaje la lista sale vacía.",
		en = "Your other characters, which Agio knows once you log in with them. Pick one to see what it receives; with one character the list is empty.",
	},
	alts_rules_title = { es = "Reglas del alt", en = "Alt rules" },
	alts_rules_text = {
		es = "Tú decides qué recibe cada alt: objetos sueltos, categorías o búsquedas. La regla de un objeto manda sobre las demás.",
		en = "You decide what each alt receives: single items, categories or searches. An item's own rule beats the others.",
	},
	alts_market_title = { es = "Alt de mercado", en = "Market alt" },
	alts_market_text = {
		es = "Lo que ninguna regla reparte va a este alt. Si no eliges uno, se queda en tus bolsas.",
		en = "What no rule covers goes to this alt. If you pick none, it stays in your bags.",
	},
	alts_suggest_title = { es = "Sugerencias", en = "Suggestions" },
	alts_suggest_text = {
		es = "Te propone lo que le enviaste 3 veces en 30 días o lo que usa su profesión; Añadir lo vuelve regla.",
		en = "Suggests what you sent it 3 times in 30 days or what its profession uses; Add makes it a rule.",
	},
	alts_sendnow_title = { es = "Enviar ahora", en = "Send now" },
	alts_sendnow_text = {
		es = "Agio reparte lo de tus bolsas según esas reglas en Envío; nada sale hasta que pulses Enviar.",
		en = "Agio shares out your bag items by these rules in Send; nothing leaves until you press Send.",
	},
})

Agio.Tour.Register({
	window = "mail",
	section = "open",
	strings = TOUR,
	steps = {
		Step("collect", "open_collect", "left"),
		Step("filters", "open_filters", "left"),
		Step("list", "open_list", "left"),
		Step("expiring", "open_expiring"),
	},
})

Agio.Tour.Register({
	window = "mail",
	section = "send",
	strings = TOUR,
	steps = {
		Step("sendItems", "send_items", "left"),
		Step("sendMode", "send_mode"),
		Step("sendGo", "send_go", "left"),
		Step("recipient", "send_recipient", "left"),
	},
})

Agio.Tour.Register({
	window = "mail",
	section = "alts",
	strings = TOUR,
	steps = {
		Step("altsList", "alts_list", "left"),
		Step("altsRules", "alts_rules"),
		Step("altsValue", "alts_market"),
		Step("altsSuggest", "alts_suggest", "left"),
		Step("altsSendNow", "alts_sendnow", "left"),
	},
})
