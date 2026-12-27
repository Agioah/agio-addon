local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour data of the buy lists window, shared by the Auction House Buy and Ver subasta tours (window "ah",
-- sections "buy" and "buy_browse"). The lists window has no tour of its own: its steps are appended once to both tours,
-- and only the Auction House's "?" runs them. Every zone is read from QuickBuyList.TourParts (nil while the window is not
-- drawn or is a strip): the engine skips the steps whose zone is not there. The refresh step is skipped in browse mode,
-- because there the refresh button only refuses the action (no auction house is open).

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("tour_buy", {
		picker_title = { es = "Cambiar de lista", en = "Switch list" },
		picker_text = {
			es = "Ten una lista para cada compra: cámbialas desde Listas, y crea o edita las que quieras.",
			en = "Keep a list for each purchase: switch them from Lists, and create or edit any of them.",
		},
		add_title = { es = "Añadir objetos", en = "Add items" },
		add_text = {
			es = "Añade objetos escribiendo su nombre y pulsando Intro; separa varios nombres con ;.",
			en = "Add items by typing their name and pressing Enter; separate several names with ;.",
		},
		refresh_title = { es = "Precios al día", en = "Up-to-date prices" },
		refresh_text = {
			es = "Actualiza los precios de todas tus listas antes de comprar y mira de cuándo son.",
			en = "Refresh the prices of all your lists before you buy, and check how old they are.",
		},
		order_title = { es = "Ordenar la lista", en = "Sort the list" },
		order_text = {
			es = "Ordena por precio o por % del mercado para comparar antes de comprar.",
			en = "Sort by price or % of market to compare before you buy.",
		},
		row_title = { es = "Abrir en Comprar", en = "Open in Buy" },
		row_text = {
			es = "Un clic en un objeto lo abre en Comprar, con sus ofertas de subasta a la vista.",
			en = "One click on an item opens it in Buy, with its auction offers in view.",
		},
		group_title = { es = "Agrupar objetos", en = "Group items" },
		group_text = {
			es = "Arrastra un objeto sobre un grupo para moverlo; borrar el grupo no borra sus objetos.",
			en = "Drag an item onto a group to move it; deleting a group keeps its items in the list.",
		},
	})
end

local function BrowseOn()
	return Agio.AH ~= nil and type(Agio.AH.IsBrowse) == "function" and Agio.AH.IsBrowse() == true
end

local function Parts()
	local Quick = Agio.UI and Agio.UI.QuickBuyList
	return Quick and Quick.TourParts and Quick.TourParts() or nil
end

--- The frames of the zone that are shown: one frame, a list of them (the engine joins their box), or nil.
local function Visible(...)
	local out = {}
	for i = 1, select("#", ...) do
		local f = select(i, ...)
		if f and f.IsVisible and f:IsVisible() then
			out[#out + 1] = f
		end
	end
	if #out == 0 then
		return nil
	end
	if #out == 1 then
		return out[1]
	end
	return out
end

local function Reveal()
	local Quick = Agio.UI and Agio.UI.QuickBuyList
	if Quick and Quick.TourReveal then
		Quick.TourReveal()
	end
end

Agio.UI = Agio.UI or {}
Agio.UI.AHTourListSteps = {
	{
		mouse = "left",
		at = function()
			local p = Parts()
			return p and Visible(p.listName, p.listsBtn)
		end,
		title = "picker_title",
		text = "picker_text",
	},
	{
		at = function()
			local p = Parts()
			return p and Visible(p.search, p.suggestions)
		end,
		title = "add_title",
		text = "add_text",
	},
	{
		mouse = "left",
		at = function()
			if BrowseOn() then
				return nil
			end
			local p = Parts()
			return p and Visible(p.refresh, p.status)
		end,
		title = "refresh_title",
		text = "refresh_text",
	},
	{
		mouse = "left",
		at = function()
			local p = Parts()
			return p and Visible(p.orderBar)
		end,
		title = "order_title",
		text = "order_text",
	},
	{
		mouse = "left",
		at = function()
			local p = Parts()
			return p and Visible(p.row)
		end,
		title = "row_title",
		text = "row_text",
	},
	{
		mouse = "drag",
		at = function()
			local p = Parts()
			if p and not p.group and p.hasGroups then
				-- The first group is below the top of the body: scroll it into view, then read it.
				Reveal()
				p = Parts()
			end
			return p and Visible(p.group)
		end,
		title = "group_title",
		text = "group_text",
		reveal = Reveal,
	},
}
