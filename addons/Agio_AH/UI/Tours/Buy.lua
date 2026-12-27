local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): the one tour of the Buy section of the Auction House and of Ver subasta (the
-- browse mode, section "buy_browse"). It walks the window from top to bottom as the eye reads it and explains only the
-- main thing in each zone. Every zone is read from the window's tourParts (published by AHFrame, BuyView and
-- SideChartPanel); a zone that is not drawn now is skipped by the engine. Near the end both tours share the buy lists
-- window's steps (UI/Tours/Lists.lua) and close on its minimise button or strip: the lists window has no tour of its own.
-- Exception (owner request): in the live Buy tour
-- (never in browse mode) reveal may probe up to three categories through the normal gate when nothing is known, wait for
-- the browse index and offers, and mark an offer near the middle on the middle-click step. It never buys, confirms, posts, writes a
-- preference or replaces the player's selection or mark; onEnd clears the mark and keeps the category it opened.
-- Three steps have a text that depends on the state: `text` is then a function(window) that returns the key to show.

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("tour_buy", {
		buy_search_title = { es = "Busca objetos", en = "Find items" },
		buy_search_text = {
			es = "Encuentra objetos por nombre o en Categorías; al elegir uno, sus ofertas aparecen en el centro.",
			en = "Find items by name or in Categories; choose one and its offers appear in the center.",
		},
		buy_search_quick_text = {
			es = "Busca por nombre o en Categorías. Más rápido: Shift + clic derecho en un objeto de tus bolsas o de otra ventana, y se busca aquí.",
			en = "Search by name or in Categories. Faster: Shift + right click an item in your bags or in another window, and it is searched here.",
		},
		buy_qty_title = { es = "Cantidad y barra", en = "Quantity and bar" },
		buy_qty_text = {
			es = "Elige cuánto compras con Cantidad, Stack o Max; la barra se pone roja si el precio supera tu límite.",
			en = "Pick how much to buy with Quantity, Stack or Max; the bar turns red when the price is over your limit.",
		},
		buy_mid_title = { es = "Lote rentable", en = "Profitable batch" },
		buy_mid_text = {
			es = "Clic del medio en tu precio de reventa: lo que deja ganancia se pone verde y llena la cantidad. Comprar se lleva ese lote; este clic nunca compra.",
			en = "Middle click the price you would resell at: what leaves a profit turns green and fills the quantity. Buy takes that batch; this click never buys.",
		},
		buy_mid_single_text = {
			es = "Clic del medio en el precio al que revenderías: lo que deja ganancia se pone verde. Comprar se lleva las verdes una a una; este clic nunca compra.",
			en = "Middle click the price you would resell at: offers with a profit turn green. Buy takes them one at a time; the middle click never buys.",
		},
		buy_buy_title = { es = "Comprar", en = "Buy" },
		buy_buy_ask_text = {
			es = "Modo Preguntar: una ventana te muestra el total y nada se compra hasta que confirmas. Cámbialo en Configuración > Casa de subastas.",
			en = "Ask mode: a window shows the total and nothing is bought until you confirm. Change it in Configuration > Auction House.",
		},
		buy_buy_quick_text = {
			es = "Modo Rápido: sin ventana, Comprar pasa a Confirmar y el segundo clic compra. Cámbialo en Configuración > Casa de subastas.",
			en = "Quick mode: no window, Buy turns into Confirm and the second click buys. Change it in Configuration > Auction House.",
		},
		buy_price_title = { es = "Precio y gráfico", en = "Price and chart" },
		buy_price_text = {
			es = "Compara el precio de cada casa; Periodo cambia el rango del gráfico.",
			en = "Compare each house's price; Period changes the chart range.",
		},
		buy_scan_title = { es = "Full Scan", en = "Full Scan" },
		buy_scan_text = {
			es = "Actualiza los precios de todas las subastas; la barra muestra cuánto falta.",
			en = "Update the prices of every auction; the bar shows how far it has got.",
		},
		buy_lists_title = { es = "Listas de compra", en = "Buy lists" },
		buy_lists_text = {
			es = "Guarda lo que buscas en tus listas, y minimízalas a una tira para ganar espacio.",
			en = "Keep what you look for in your lists, and minimize them to a strip to gain room.",
		},
		browse_source_title = { es = "Origen de precios", en = "Price source" },
		browse_source_text = {
			es = "Mira de dónde salen los precios y de cuándo es tu último escaneo.",
			en = "You will see where the prices come from and the date of your last scan.",
		},
		browse_list_title = { es = "Explora objetos", en = "Explore items" },
		browse_list_text = {
			es = "Explora los objetos que Agio conoce y elige uno para ver su precio por casa.",
			en = "Explore the items Agio knows and choose one to see its price in each house.",
		},
		browse_price_title = { es = "Precio y gráfico", en = "Price and chart" },
		browse_price_text = {
			es = "Compara el último precio de cada casa; Periodo cambia el historial, y aquí no hay compras.",
			en = "Compare the last price of each house; Period changes the history, and nothing is bought here.",
		},
		buy_waiting_text = {
			es = "Esperando los primeros objetos y ofertas de la subasta para mostrarte esta zona.",
			en = "Waiting for the first items and offers from the auction house to show this zone.",
		},
		buy_nodata_text = {
			es = "Aún no llegaron objetos u ofertas. Elige una categoría o haz un Full Scan para ver esta zona en acción.",
			en = "No items or offers arrived yet. Pick a category or run a Full Scan to see this zone in action.",
		},
		browse_empty_title = { es = "Aún sin datos", en = "No data yet" },
		browse_empty_text = {
			es = "Sin consultas aquí: abre la casa de subastas y ejecuta un Full Scan para llenar esta vista.",
			en = "No queries here: open the auction house and run a Full Scan to fill this view.",
		},
	})
end

-- The frame at a path of the window's tourParts ("buy.search", "side.houses", "lists"). A part that is a function is called
-- now: it returns the frame of the moment. Nil when the window or the part is missing.
---@param window table|nil
---@param path string
---@return table|nil
local function Part(window, path)
	local node = window and window.tourParts or nil
	for key in path:gmatch("[^%.]+") do
		if type(node) ~= "table" then
			return nil
		end
		node = node[key]
	end
	if type(node) == "function" then
		node = node()
	end
	-- A client frame is a userdata; a test frame is a table.
	if type(node) == "table" or type(node) == "userdata" then
		return node
	end
	return nil
end

-- The zones of one step that are drawn now: one frame, a list of frames (the engine joins their box), or nil when none is.
---@param window table|nil
---@param paths string[]
---@return table|table[]|nil
local function Zone(window, paths)
	local shown = {}
	for i = 1, #paths do
		local frame = Part(window, paths[i])
		if frame and type(frame.IsVisible) == "function" and frame:IsVisible() then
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

-- The purchase mode the player has now: Quick (ahGoblinMode) or Ask (the default).
---@return boolean
local function QuickMode()
	return Agio.Config ~= nil and Agio.Config.Get ~= nil and Agio.Config.Get("ahGoblinMode") == true
end

-- The Buy view's tour preview helpers (SelectFirstItem, MarkFirstOffer, ClearTourMark, OnOffersReady), or nil.
---@param window table|nil
---@return table|nil
local function TourApi(window)
	local viewOf = type(window) == "table" and window._viewOf or nil
	local view = type(viewOf) == "function" and viewOf("buy") or nil
	return type(view) == "table" and view.tour or nil
end

local function ProbeState(window)
	local api = TourApi(window)
	if api and type(api.GetProbeState) == "function" then
		return api.GetProbeState()
	end
	return "idle"
end

local function IsWaitingState(state)
	return state == "waiting_index" or state == "waiting_rows" or state == "waiting_offers"
end

local function IsEmptyOrTimeoutState(state)
	return state == "empty" or state == "timeout" or state == "blocked"
end

local function BrowseHasData(window)
	local api = TourApi(window)
	if api and type(api.HasData) == "function" then
		return api.HasData() == true
	end
	return false
end

local function EnsureFirstItem(window)
	local api = TourApi(window)
	if not api then
		return
	end
	if type(api.OnProbeUpdate) == "function" then
		api.OnProbeUpdate(function()
			if Agio.Tour and Agio.Tour.Refresh then
				Agio.Tour.Refresh(window)
			end
		end)
	end
	if type(api.SelectFirstItem) == "function" then
		api.SelectFirstItem()
	end
end

local function MarkFirstOfferWhenReady(window)
	local api = TourApi(window)
	if not api then
		return
	end
	if type(api.OnProbeUpdate) == "function" then
		api.OnProbeUpdate(function()
			if Agio.Tour and Agio.Tour.Refresh then
				Agio.Tour.Refresh(window)
			end
		end)
	end
	if type(api.SelectFirstItem) == "function" then
		api.SelectFirstItem()
	end
	if type(api.MarkFirstOffer) == "function" and api.MarkFirstOffer() then
		return
	end
	if type(api.OnOffersReady) == "function" then
		api.OnOffersReady(function(count)
			if (count or 0) > 0 and api.MarkFirstOffer and api.MarkFirstOffer() then
				if Agio.Tour and Agio.Tour.Refresh then
					Agio.Tour.Refresh(window)
				end
			end
		end)
	end
end

local function ClearTourPreview(window)
	local api = TourApi(window)
	if not api then
		return
	end
	if type(api.OnProbeUpdate) == "function" then
		api.OnProbeUpdate(nil)
	end
	if type(api.OnOffersReady) == "function" then
		api.OnOffersReady(nil)
	end
	if type(api.ClearTourMark) == "function" then
		api.ClearTourMark()
	end
end

local ListSteps = (Agio.UI and Agio.UI.AHTourListSteps) or {}
local MinimiseStep = {
	-- The lists window docked beside the house: its minimise button, or its strip when minimised.
	mouse = "left",
	at = function(window)
		return Zone(window, { "lists" })
	end,
	title = "buy_lists_title",
	text = "buy_lists_text",
}

-- Appends the shared buy lists steps once to each of the two tours, then the minimise button / strip step as the last one.
---@param steps AgioTourStep[]
---@return AgioTourStep[]
local function WithListsSteps(steps)
	for i = 1, #ListSteps do
		steps[#steps + 1] = ListSteps[i]
	end
	steps[#steps + 1] = MinimiseStep
	return steps
end

if Agio.Tour and Agio.Tour.Register then
	Agio.Tour.Register({
		window = "ah",
		section = "buy",
		strings = "tour_buy",
		onEnd = function(window)
			ClearTourPreview(window)
		end,
		steps = WithListsSteps({
			{
				-- Left column: find the item (search, mode tabs, categories and the list).
				mouse = "left",
				reveal = EnsureFirstItem,
				at = function(window)
					return Zone(window, { "buy.search", "buy.refresh", "buy.modes", "buy.tree", "buy.items" })
				end,
				title = "buy_search_title",
				-- The quick search of another window (Core/QuickSearch.lua), told only while its default click is on.
				text = function()
					local click = Agio.Config and Agio.Config.Get and Agio.Config.Get("ahQuickSearchModifier") or "shift_right"
					return click == "shift_right" and "buy_search_quick_text" or "buy_search_text"
				end,
			},
			{
				-- Top of the centre: the quantity and the profit bar.
				reveal = EnsureFirstItem,
				at = function(window)
					return Zone(window, { "buy.quantity", "buy.unit", "buy.stackSize", "buy.bar" })
				end,
				title = "buy_qty_title",
				text = function(window)
					local st = ProbeState(window)
					if IsWaitingState(st) then
						return "buy_waiting_text"
					end
					if IsEmptyOrTimeoutState(st) then
						return "buy_nodata_text"
					end
					return "buy_qty_text"
				end,
			},
			{
				-- The profit batch: the middle click on the resale price. It calculates and never buys.
				mouse = "middle",
				reveal = MarkFirstOfferWhenReady,
				at = function(window)
					local st = ProbeState(window)
					if IsEmptyOrTimeoutState(st) then
						return nil
					end
					return Zone(window, { "buy.offers", "buy.offersEmpty", "buy.hint" })
				end,
				title = "buy_mid_title",
				-- A non-stackable item (its quantity selector is hidden while it is selected) buys one piece per click.
				text = function(window)
					local st = ProbeState(window)
					if IsWaitingState(st) then
						return "buy_waiting_text"
					end
					if IsEmptyOrTimeoutState(st) then
						return "buy_nodata_text"
					end
					local unit = Part(window, "buy.unit")
					if unit and not unit:IsVisible() then
						return "buy_mid_single_text"
					end
					return "buy_mid_text"
				end,
			},
			{
				-- The row button: the purchase, with the confirmation of the mode the player has now.
				mouse = "left",
				at = function(window)
					return Zone(window, { "buy.firstBuy" })
				end,
				title = "buy_buy_title",
				text = function()
					return QuickMode() and "buy_buy_quick_text" or "buy_buy_ask_text"
				end,
			},
			{
				-- Right column: the price of each house and the chart with its period.
				at = function(window)
					return Zone(window, { "side.houses", "side.range", "side.chart" })
				end,
				title = "buy_price_title",
				text = "buy_price_text",
			},
			{
				-- Footer: the Full Scan and its progress.
				mouse = "left",
				at = function(window)
					return Zone(window, { "fullScan", "status" })
				end,
				title = "buy_scan_title",
				text = "buy_scan_text",
			},
		}),
	})

	-- Ver subasta: the same window with no auction house open. Its own section, so the tour names what this mode shows.
	Agio.Tour.Register({
		window = "ah",
		section = "buy_browse",
		strings = "tour_buy",
		onEnd = function(window)
			ClearTourPreview(window)
		end,
		steps = WithListsSteps({
			{
				at = function(window)
					return Zone(window, { "source" })
				end,
				title = "browse_source_title",
				text = "browse_source_text",
			},
			{
				at = function(window)
					if BrowseHasData(window) then
						return nil
					end
					return Zone(window, { "buy.items", "buy.tree", "source" })
				end,
				title = "browse_empty_title",
				text = "browse_empty_text",
			},
			{
				mouse = "left",
				at = function(window)
					if not BrowseHasData(window) then
						return nil
					end
					return Zone(window, { "buy.search", "buy.tree", "buy.modes", "buy.items" })
				end,
				title = "browse_list_title",
				text = "browse_list_text",
			},
			{
				reveal = EnsureFirstItem,
				at = function(window)
					if not BrowseHasData(window) then
						return nil
					end
					return Zone(window, { "side.houses", "side.stats", "side.range", "side.chart" })
				end,
				title = "browse_price_title",
				text = "browse_price_text",
			},
		}),
	})
end
