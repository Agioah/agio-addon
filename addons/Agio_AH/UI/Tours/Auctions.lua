local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): the steps of the My Auctions section of the Auction House, from the top of the
-- section down, the main thing of each zone only.

-- The frame when it is on screen, else nil: the engine skips a step whose zone is hidden.
local function Visible(frame)
	if frame and frame.IsVisible and frame:IsVisible() then
		return frame
	end
	return nil
end

-- The shown frames among the given ones, as the joined box of the step, or nil when none is shown.
local function Joined(...)
	local out = {}
	for i = 1, select("#", ...) do
		local frame = Visible((select(i, ...)))
		if frame then out[#out + 1] = frame end
	end
	if #out == 0 then return nil end
	return out
end

-- The zones the view publishes (AuctionsView.GetTourParts), or nil when the view is not built.
local function Parts()
	local view = Agio.UI and Agio.UI.AuctionsView
	return view and view.GetTourParts and view.GetTourParts() or nil
end

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("tour_auctions", {
		totals_title = { es = "Totales", en = "Totals" },
		totals_text = {
			es = "Ve cuánto oro neto te espera en el buzón y cuánto vale lo que sigue en venta.",
			en = "See the net gold waiting for you in the mailbox and what your active auctions are worth.",
		},
		bar_title = { es = "Filtros y Undercuts", en = "Filters and Undercuts" },
		bar_text = {
			es = "Separa las vendidas de las activas, y pulsa Undercuts para comparar tus precios.",
			en = "Separate sold from active auctions, and press Undercuts to compare your prices.",
		},
		list_title = { es = "Tus subastas", en = "Your auctions" },
		list_text = {
			es = "Mira cuánto le queda a cada subasta y si tu precio sigue siendo el más bajo.",
			en = "Check how much each auction has left and whether your price is still the lowest.",
		},
		cancel_title = { es = "Cancelar", en = "Cancel" },
		cancel_text = {
			es = "Quita una subasta del mercado; el depósito que pagaste al publicarla se pierde.",
			en = "Removes an auction from the market; the deposit you paid to post it is lost.",
		},
		empty_title = { es = "Sin subastas", en = "No auctions" },
		empty_text = {
			es = "Si no tienes subastas, verás solo un aviso; al publicar desde Vender, aparecerán aquí.",
			en = "With no auctions you see only a notice; once you post from Sell, they appear here.",
		},
	})
end

if Agio.Tour and Agio.Tour.Register then
	Agio.Tour.Register({
		window = "ah",
		section = "auctions",
		strings = "tour_auctions",
		steps = {
			{
				at = function()
					local p = Parts()
					return p and Visible(p.totals) or nil
				end,
				title = "totals_title",
				text = "totals_text",
			},
			{
				mouse = "left",
				at = function()
					local p = Parts()
					if not p then return nil end
					return Joined(p.filters, p.undercut)
				end,
				title = "bar_title",
				text = "bar_text",
			},
			{
				at = function()
					local p = Parts()
					if not p then return nil end
					local header, box = p.list[1], p.list[2]
					if not Visible(box) then return nil end
					return { header, box }
				end,
				title = "list_title",
				text = "list_text",
			},
			{
				mouse = "left",
				at = function()
					local p = Parts()
					return p and Visible(p.firstCancel()) or nil
				end,
				title = "cancel_title",
				text = "cancel_text",
			},
			{
				at = function()
					local p = Parts()
					return p and Visible(p.empty) or nil
				end,
				title = "empty_title",
				text = "empty_text",
			},
		},
	})
end
