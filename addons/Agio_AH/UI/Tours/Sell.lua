local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): the main steps of the Sell section of the Auction House, one tour through
-- the section. Every zone is a frame that SellView publishes in its `tourParts` table, read from the window's Sell view at
-- each step (nil while the view is not built or the zone is hidden: the engine skips that step). A step never clicks,
-- selects, buys, posts or writes anything.

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("tour_sell", {
		bags_title = { es = "Tus objetos", en = "Your items" },
		bags_text = {
			es = "Elige un objeto de tus bolsas para venderlo; su número es lo que llevas.",
			en = "Pick an item from your bags to sell it; the number is what you carry.",
		},
		price_title = { es = "Precio por unidad", en = "Price per unit" },
		price_text = {
			es = "Te sugiere un precio según el mercado y la competencia. Sin precio de mercado, no hay sugerencia.",
			en = "It suggests a price from the market and the competition. With no market price, there is no suggestion.",
		},
		comp_title = { es = "Copia un precio", en = "Copy a price" },
		comp_text = {
			es = "Un clic en una fila copia su precio al instante, sin comprar nada.",
			en = "One click on a row copies its price at once, without buying anything.",
		},
		radar_title = { es = "Marca el lote", en = "Mark a lot" },
		radar_text = {
			es = "El clic central marca el lote rentable hasta esa fila; solo calcula y nunca compra.",
			en = "The middle click marks the profitable lot up to that row; it only calculates and never buys.",
		},
		buy_title = { es = "Comprar aquí", en = "Buy from here" },
		buy_text = {
			es = "Cómprale a quien vende más barato que tú y revende a tu precio. Se lleva la fila entera; si no se apila, una pieza por clic.",
			en = "Buy out whoever sells cheaper than you and resell at your price. It takes the whole row; if it does not stack, one per click.",
		},
		post_title = { es = "Publicar", en = "Post" },
		post_text = {
			es = "Publica la subasta con lo elegido; si está apagado, pasa el ratón para ver por qué.",
			en = "Post the auction with your choices; if it is off, hover over it to see why.",
		},
	})
end

-- The Sell view of the window (window._viewOf, nil until the tab is built) and its published zones.
local function ZonesOf(window)
	local viewOf = type(window) == "table" and window._viewOf or nil
	local view = type(viewOf) == "function" and viewOf("sell") or nil
	return type(view) == "table" and type(view.tourParts) == "table" and view.tourParts or nil
end

local function IsShownZone(frame)
	if type(frame) ~= "table" then
		return false
	end
	if frame.IsVisible then
		return frame:IsVisible() == true
	end
	return frame.IsShown ~= nil and frame:IsShown() == true
end

-- The visible frames of the named zones, in order; nil when none of them is on screen.
local function Zone(window, names)
	local zones = ZonesOf(window)
	if not zones then
		return nil
	end
	local out = {}
	for i = 1, #names do
		local frame = zones[names[i]]
		if IsShownZone(frame) then
			out[#out + 1] = frame
		end
	end
	if #out == 0 then
		return nil
	end
	return out
end

if Agio.Tour and Agio.Tour.Register then
	Agio.Tour.Register({
		window = "ah",
		section = "sell",
		strings = "tour_sell",
		steps = {
			{ at = function(window) return Zone(window, { "bags", "refresh" }) end, title = "bags_title", text = "bags_text", mouse = "left" },
			{ at = function(window) return Zone(window, { "price", "useRecommended" }) end, title = "price_title", text = "price_text" },
			{ at = function(window) return Zone(window, { "competition" }) end, title = "comp_title", text = "comp_text", mouse = "left" },
			{ at = function(window) return Zone(window, { "radar", "compRows" }) end, title = "radar_title", text = "radar_text", mouse = "middle" },
			{ at = function(window) return Zone(window, { "compRows" }) end, title = "buy_title", text = "buy_text" },
			{ at = function(window) return Zone(window, { "publish" }) end, title = "post_title", text = "post_text" },
		},
	})
end
