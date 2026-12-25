local Agio = _G.Agio or {}
_G.Agio = Agio

-- Guided tour (Agio.Tour, core UI/Tour.lua): the steps of the item finder (window key "finder", one section "_").
-- One tour through the whole window, from the top as the eye reads it, with its main things only.
-- Every zone is read when its step is shown, through Agio.UI.ItemFinder.TourParts; a zone that is not shown skips its step.
-- The steps never click, search or write a preference: they only light the frames and scroll the list to them.

Agio.Strings.Register("tour_finder", {
	win_title = { es = "Abrir y cerrar", en = "Open and close" },
	win_text = {
		es = "Ábrelo con su atajo o desde el minimapa; Escape lo cierra al instante.",
		en = "Open it with its shortcut or from the minimap; Escape closes it at once.",
	},
	search_title = { es = "Busca tus objetos", en = "Find your items" },
	search_text = {
		es = "Escribe parte del nombre o varios con «;»; con la subasta abierta, Enter lo busca allí.",
		en = "Type part of a name or several with «;»; with the Auction House open, Enter searches there.",
	},
	list_title = { es = "Tus objetos", en = "Your items" },
	list_text = {
		es = "Haz clic en una fila para ver dónde está cada unidad; sin objetos verás «Ningún objeto coincide».",
		en = "Click a row to see where each unit is; with no items you will see «No item matches».",
	},
	where_title = { es = "Dónde está", en = "Where it is" },
	where_text = {
		es = "Ves cada personaje con sus unidades en bolsas, banco, correo y subasta.",
		en = "See each character's units in bags, bank, mail and auction.",
	},
})

--- The frames of the zones, read now (nil when the panel is not built).
local function Parts()
	local UI = Agio.UI and Agio.UI.ItemFinder or nil
	return UI and UI.TourParts and UI.TourParts() or nil
end

--- The frame when it is shown, else nil.
local function Shown(frame)
	if frame and frame:IsShown() then
		return frame
	end
	return nil
end

--- Scrolls the list to a frame of the zones (no-op when there is none).
local function RevealFrame(frame)
	local UI = Agio.UI and Agio.UI.ItemFinder or nil
	if frame and UI and UI.TourReveal then
		UI.TourReveal(frame)
	end
end

--- The title bar (the shortcut and Escape are about the window as a whole).
local function WindowZone(window)
	if not window then
		return nil
	end
	return Shown(window.titleBar)
end

--- The search box.
local function SearchZone()
	local parts = Parts()
	return parts and Shown(parts.search) or nil
end

--- The owned header and the first row, joined: the list the player reads (the header alone when no row is shown).
local function ListZone()
	local parts = Parts()
	if not parts then
		return nil
	end
	local zone = {}
	local header = Shown(parts.header)
	if header then
		zone[#zone + 1] = header
	end
	local row = Shown(parts.row)
	if row then
		zone[#zone + 1] = row
	end
	if #zone == 0 then
		return nil
	end
	return zone
end

--- The open row's first line, or the first row when no row is open (the step explains what the row opens).
local function DetailZone()
	local parts = Parts()
	if not parts then
		return nil
	end
	return Shown(parts.line) or Shown(parts.row)
end

Agio.Tour.Register({
	window = "finder",
	section = "_",
	strings = "tour_finder",
	steps = {
		{
			at = WindowZone,
			title = "win_title",
			text = "win_text",
		},
		{
			at = SearchZone,
			title = "search_title",
			text = "search_text",
		},
		{
			mouse = "left",
			at = ListZone,
			title = "list_title",
			text = "list_text",
			reveal = function()
				local parts = Parts()
				RevealFrame(parts and parts.header or nil)
			end,
		},
		{
			at = DetailZone,
			title = "where_title",
			text = "where_text",
			reveal = function()
				local parts = Parts()
				RevealFrame(parts and (parts.line or parts.row) or nil)
			end,
		},
	},
})
