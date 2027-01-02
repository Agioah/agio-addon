local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

-- QuickBuyList: the buy lists window ("Listas de compra") of the Auction House. It opens with the Auction House window
-- (every tab, and browse mode) and closes only with it: it has no close button and no toggle. A window of
-- Theme.Window.Create (frame AgioQuickBuyListFrame, layout key quickList). It is always docked to the left or right edge
-- of the Auction House window (4 px gap), follows its height and closes with it; the width is 340 px by default and
-- resizes between 300 and 460 px. The title bar holds the active list's name (with a star for the fixed Favorites list),
-- the minimise chevron and the one Listas menu. Minimised, it rolls into a 44 px strip (the chevron at its top and the item
-- count at its bottom, no word); a click on the strip opens it again. A drag by the title bar or the strip moves
-- it to the other side of the Auction House (QuickBuyDock.lua does the roll and the drag).
-- Under the title bar: one search box ("Buscar o añadir…") with the shared ItemMatch matcher and the refresh icon, the suggestions
-- box ("Añadir a <lista>", up to 5 items not in the list), the count and order bar (Manual, Nombre, Precio, % del
-- mercado; manual keeps the stored order), the body (the list root items, its collapsible groups and the unresolved
-- group) and the status bar ("Precios del último escaneo", "Actualizando precios: x de y", "Precios de hace N min").
-- Rows show icon, name, price and % of market, with a hover menu (⋯): search in the auction house, move to a group or no
-- group, remove from the list. Clicking a row shows the item in the Buy tab; its highlight follows the Buy tab selection.
-- Editing, export and import live in one "Editar como texto" dialog. Undo is a session stack in BuyListsTransfer.
local Theme = Agio.Theme
local Text = Theme.Text
local Dock = Agio.UI.QuickBuyDock -- the roll and the drag of the window (QuickBuyDock.lua, loaded before this file)

local QuickBuyList = {}
Agio.UI.QuickBuyList = QuickBuyList

---@class AgioQuickStrip: Button
---@field _tooltip string

---@class AgioQuickMoreButton: Button
---@field _row any

---@class AgioQuickSugRow: Button
---@field _plus Texture
---@field _ico Texture
---@field _icoBox Frame
---@field _name FontString
---@field _fullName string|nil
---@field _price FontString
---@field _hit table

---@class AgioQuickItemRow: AHListRow
---@field _favBtn Button the favorite ribbon (FavoriteRibbon, #250)
---@field _favBase Texture the dark edge under the ribbon
---@field _favTex Texture the ribbon
---@field _favAllowed boolean|nil the row shows the ribbon at all
---@field _favOn boolean|nil the item is a favorite
---@field _dragBg Texture
---@field _ico Texture
---@field _icoBox Frame
---@field _plus Texture the plus icon of the "Nuevo grupo" line
---@field _q FontString
---@field _name FontString
---@field _price FontString
---@field _pct FontString
---@field _more AgioQuickMoreButton
---@field _refresh function
---@field _entry table|nil
---@field _hovered boolean|nil
---@field _row AgioQuickItemRow|nil

---@class AgioQuickSection: Button
---@field _chev Texture
---@field _dragBg Texture
---@field _dropIsSection boolean|nil
---@field _label FontString
---@field _count FontString
---@field _more AgioQuickMoreButton
---@field _refresh function
---@field _kind string|nil
---@field _node table|nil
---@field _hovered boolean|nil

---@class AgioQuickOrderButton: Button
---@field _label FontString
---@field _chev Texture

local K = {}
K.LOG = "ah.quick"
K.FRAME_NAME = "AgioQuickBuyListFrame"
K.LAYOUT_KEY = "quickList"
K.DEFAULT_W, K.MIN_W, K.MAX_W = 340, 300, 460
K.DEFAULT_H, K.MIN_H, K.MAX_H = 680, 360, 960
K.MARGIN = 11
K.BOX_SIDE = 7
K.FOOT_H = 38
K.LOGO_X, K.LOGO_X_LEFT, K.LOGO_SIZE, K.LOGO_GAP = 43, 15, 18, 8
K.STAR_SIZE, K.STAR_GAP = 15, 6
-- Base sizes of the Text roles used with Text.Apply (Theme/Text.lua ROLE_SIZE). They are passed explicitly where a font
-- string changes role: Text.Apply keeps the base size of the string it was created with otherwise.
K.SIZE_CELL, K.SIZE_TEXT, K.SIZE_DIM = 12, 11, 10
K.DOCK_GAP = 4
K.LIST_H = 24
K.LIST_PAD, K.LIST_GAP, K.LIST_CHEV = 9, 2, 14
K.SEARCH_H = 30
K.SEARCH_TOP = 10
K.SEARCH_GAP = 6
K.ICON_BTN = 28
K.CLOSE_INSET, K.CLOSE_SIZE, K.CLOSE_GAP = 9, 28, 8 -- the minimise button sits where the close button was
K.STRIP_PAD = 12 -- the minimised strip: the chevron and the count sit this far from its top and bottom
K.NAME_DY = 2
K.EMPTY_ICON, K.EMPTY_GAP, K.EMPTY_PAD = 28, 8, 20
K.PRICE_DX = 3
-- The default row height. BuildEntries takes the variation's row height (--rowh) for the rows of each build.
K.ROW_H = 34
K.SECTION_H = 28
K.ROW_ICON = 24
K.ROW_PAD = 8
K.MORE_RIGHT = 4
K.ICON_SLOT = 24
K.PCT_W = 40
K.PRICE_CACHE_MAX = 512 -- the most price widths kept at once; a full cache starts again (see MeasurePrice)
K.EDGE = 6
K.COL_GAP = 8
K.BAR_INSET = 0
K.BAR_PAD = 13
K.ORDER_BAR_H = 19
K.ORDER_GAP, K.ORDER_CHEV = 2, 14
K.SUG_HEADER_H = 20
K.SUG_ROW_H = 28
K.SUG_PAD = 4
K.WHEEL_PX = K.ROW_H * 2 -- read again with the row height, in BuildEntries
K.VIEW_FALLBACK_PX = 400
K.NAME_GAP = 8
K.NAME_MIN_LABEL = 16
K.NAME_REFRESH_SEC = 0.5
K.SEARCH_LIMIT = 200
K.SUGGEST_LIMIT = 5
K.FLASH_SEC = 2
K.FALLBACK_ICON = 134400

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("quickbuy", {
		search_placeholder = { es = "Buscar o añadir (separa con ;)", en = "Search or add (separate with ;)" },
		search_tip = {
			es = "Busca por parte del nombre. Separa varias búsquedas con ;\n\nLos objetos que ya están en la lista seleccionada no salen en las sugerencias.",
			en = "Search part of the name. Separate several searches with ;\n\nItems already in the selected list are not shown in the suggestions.",
		},
		tip_unresolved = { es = "Este texto no coincide con ningún objeto", en = "This text matches no item" },
		confirm_delete = { es = "¿Borrar «%s» y todo lo que contiene?", en = "Delete «%s» and everything in it?" },
		search_loading = { es = "Cargando el catálogo…", en = "Loading the catalogue…" },
		search_none = { es = "Ningún objeto coincide.", en = "No item matches." },
		search_not_in_list = { es = "No está en esta lista. Añádelo desde las sugerencias.", en = "Not in this list. Add it from the suggestions." },
		empty_list = { es = "Esta lista está vacía. Escribe arriba el nombre de un objeto para añadirlo.", en = "This list is empty. Type an item name above to add it." },
		empty_favorites = { es = "Aún no tienes favoritos. Pulsa la cinta de un objeto en la subasta, o escribe arriba su nombre.", en = "You have no favorites yet. Press the ribbon of an item in the auction house, or type its name above." },
		group_empty = { es = "Vacío. Arrastra objetos aquí o usa «Mover a» en su menú.", en = "Empty. Drag items here or use «Move to» in their menu." },
		suggest_header = { es = "Añadir a %s", en = "Add to %s" },
		count_one = { es = "1 objeto", en = "1 item" },
		count_many = { es = "%d objetos", en = "%d items" },
		list_dropdown = { es = "Listas", en = "Lists" },
		list_count = { es = "%s (%d)", en = "%s (%d)" },
		menu_new_list = { es = "Nueva lista", en = "New list" },
		menu_rename_list = { es = "Renombrar", en = "Rename" },
		menu_new_group = { es = "Nuevo grupo", en = "New group" },
		default_group_name = { es = "Grupo", en = "Group" },
		menu_edit_text = { es = "Editar como texto", en = "Edit as text" },
		menu_edit_key = { es = "exportar · importar", en = "export · import" },
		menu_delete_list = { es = "Borrar la lista", en = "Delete the list" },
		menu_undo = { es = "Deshacer: %s", en = "Undo: %s" },
		menu_find_ah = { es = "Buscar en la subasta", en = "Search in the auction house" },
		menu_price_alert = { es = "Avisar a este precio...", en = "Tell me at this price..." },
		menu_move_to = { es = "Mover a", en = "Move to" },
		menu_no_group = { es = "Sin grupo", en = "No group" },
		menu_remove = { es = "Quitar de la lista", en = "Remove from the list" },
		alert_title = { es = "Aviso de precio", en = "Price alert" },
		alert_body = {
			es = "Precio por unidad para «%s»\nUsa g, s o c (ej.: %s). Vacío para quitar.",
			en = "Unit price for «%s»\nUse g, s or c (e.g. %s). Leave empty to remove.",
		},
		alert_thousands = {
			es = "No uses separador de miles: escribe, por ejemplo, %s.",
			en = "Do not use a thousands separator: type, for example, %s.",
		},
		alert_remove = { es = "Quitar aviso", en = "Remove alert" },
		alert_saved = { es = "Aviso guardado para %s: %s.", en = "Alert saved for %s: %s." },
		alert_removed = { es = "Aviso quitado de %s.", en = "Alert removed from %s." },
		alert_invalid = {
			es = "Escribe un precio válido con g, s o c (ej.: %s).",
			en = "Type a valid price with g, s or c (e.g. %s).",
		},
		menu_group_rename = { es = "Renombrar", en = "Rename" },
		menu_group_delete = { es = "Borrar el grupo", en = "Delete the group" },
		tip_refresh = { es = "Actualizar los precios de la lista activa", en = "Refresh the active list's prices" },
		tip_more = { es = "Más acciones", en = "More actions" },
		tip_group_more = { es = "Acciones del grupo", en = "Group actions" },
		tip_minimise = { es = "Minimizar listas", en = "Minimize lists" },
		tip_show = { es = "Mostrar listas", en = "Show lists" },
		refresh_progress = { es = "Actualizando precios: %d de %d", en = "Updating prices: %d of %d" },
		status_last_scan = { es = "Precios del último escaneo", en = "Prices from the last scan" },
		status_now = { es = "Precios actualizados ahora", en = "Prices updated now" },
		status_minutes = { es = "Precios de hace %d min", en = "Prices from %d min ago" },
		refresh_refused_browse = {
			es = "Sin casa de subastas abierta no se actualizan precios.",
			en = "No auction house is open, so the prices are not refreshed.",
		},
		refresh_empty = { es = "La lista no tiene objetos que actualizar.", en = "The list has no items to refresh." },
		title_new_list = { es = "Nueva lista", en = "New list" },
		title_rename_list = { es = "Renombrar la lista", en = "Rename the list" },
		title_rename_group = { es = "Renombrar el grupo", en = "Rename the group" },
		title_delete_list = { es = "Borrar lista", en = "Delete list" },
		btn_save = { es = "Guardar", en = "Save" },
		btn_cancel = { es = "Cancelar", en = "Cancel" },
		btn_create = { es = "Crear", en = "Create" },
		btn_delete = { es = "Borrar", en = "Delete" },
		btn_copy = { es = "Copiar", en = "Copy" },
		btn_import_new = { es = "Importar como nueva", en = "Import as new" },
		name_placeholder = { es = "Nombre", en = "Name" },
		group_name_placeholder = { es = "Nombre del grupo", en = "Group name" },
		name_empty = { es = "Escribe un nombre.", en = "Type a name." },
		name_duplicate = { es = "Ya existe «%s».", en = "«%s» already exists." },
		name_fixed = { es = "Ese nombre no se puede cambiar.", en = "That name cannot change." },
		name_gone = { es = "Eso ya no existe.", en = "That no longer exists." },
		group_too_deep = { es = "Un grupo no puede tener otro grupo dentro.", en = "A group cannot hold another group." },
		list_created = { es = "Lista %s creada.", en = "List %s created." },
		list_renamed = { es = "Lista renombrada: %s", en = "List renamed: %s" },
		group_created = { es = "Grupo creado: %s", en = "Group created: %s" },
		group_renamed = { es = "Grupo renombrado: %s", en = "Group renamed: %s" },
		list_deleted = { es = "Lista %s borrada. Deshacer la recupera.", en = "List %s deleted. Undo restores it." },
		group_deleted = { es = "Grupo %s borrado. Sus objetos quedan en la lista.", en = "Group %s deleted. Its items stay in the list." },
		item_added = { es = "%s añadido a %s.", en = "%s added to %s." },
		item_moved = { es = "Movido a %s.", en = "Moved to %s." },
		duplicate = { es = "%s ya está en %s.", en = "%s is already in %s." },
		add_failed = { es = "No se pudo añadir el objeto.", en = "The item could not be added." },
		undo_new_list = { es = "Crear lista %s", en = "Create list %s" },
		undo_rename_list = { es = "Renombrar lista %s", en = "Rename list %s" },
		undo_new_group = { es = "Crear grupo %s", en = "Create group %s" },
		undo_rename_group = { es = "Renombrar grupo %s", en = "Rename group %s" },
		undo_delete_group = { es = "Borrar grupo %s", en = "Delete group %s" },
		undo_delete_list = { es = "Borrar lista %s", en = "Delete list %s" },
		undo_add_item = { es = "Agregar %s", en = "Add %s" },
		undo_remove_item = { es = "Quitar %s", en = "Remove %s" },
		undo_move_item = { es = "Mover %s", en = "Move %s" },
		undo_set_alert = { es = "Aviso para %s", en = "Alert for %s" },
		undo_remove_alert = { es = "Quitar aviso de %s", en = "Remove alert for %s" },
		undo_import = { es = "Importar listas", en = "Import lists" },
		undo_edit = { es = "Editar como texto", en = "Edit as text" },
		undone = { es = "Deshecho: %s", en = "Undone: %s" },
		undo_none = { es = "No hay ninguna edición que deshacer.", en = "There is no edit to undo." },
		edit_note = {
			es = "Copia el texto para exportar, o pega otro para importar.",
			en = "Copy the text to export, or paste another to import.",
		},
		copied_select = { es = "Texto seleccionado: cópialo con Ctrl+C.", en = "Text selected: copy it with Ctrl+C." },
		edit_confirm = {
			es = "¿Guardar? +%d añadidos, -%d quitados, %d sin resolver.",
			en = "Save? +%d added, -%d removed, %d unresolved.",
		},
		edit_stale = {
			es = "La lista cambió. Pulsa Guardar otra vez.",
			en = "The list changed. Press Save again.",
		},
		edit_done = {
			es = "Lista guardada: %d subgrupos y %d objetos.",
			en = "List saved: %d subgroups and %d items.",
		},
		import_done = {
			es = "Importado: %d listas, %d subgrupos y %d objetos nuevos.",
			en = "Imported: %d lists, %d subgroups and %d new items.",
		},
		import_empty = {
			es = "No se importó nada: el archivo no tiene listas.",
			en = "Nothing was imported: the file has no lists.",
		},
		unresolved_kept = {
			es = "%d textos sin objeto, en el grupo Sin resolver.",
			en = "%d texts with no item, in the Unresolved group.",
		},
		import_skipped = { es = "Omitidos: %s", en = "Skipped: %s" },
		import_flattened = {
			es = "Subgrupos unidos a su grupo: %s",
			en = "Subgroups merged into their group: %s",
		},
		import_refused = { es = "No se importó nada: %s", en = "Nothing was imported: %s" },
		reason_invalid_json = { es = "el texto no es JSON válido (%s)", en = "the text is not valid JSON (%s)" },
		reason_not_agio_lists = { es = "no es un archivo agio-lists", en = "it is not an agio-lists file" },
		reason_unsupported_version = { es = "versión no compatible", en = "version not supported" },
		reason_missing_lists = { es = "falta el campo lists", en = "the lists field is missing" },
		reason_too_large = { es = "el texto es demasiado largo", en = "the text is too long" },
		reason_too_many = { es = "tiene demasiadas listas, grupos u objetos", en = "it has too many lists, groups or items" },
		reason_bad_shape = { es = "alguna lista, grupo u objeto está mal escrito", en = "a list, group or item is malformed" },
		reason_one_list = { es = "el texto debe contener exactamente una lista", en = "the text must hold exactly one list" },
		reason_duplicate_name = { es = "ya existe otra lista con ese nombre", en = "another list already has that name" },
		reason_not_confirmed = { es = "falta confirmar los cambios", en = "the changes were not confirmed" },
		reason_nothing_to_undo = { es = "no hay ninguna edición que deshacer", en = "there is no edit to undo" },
		reason_list_gone = { es = "la lista ya no existe", en = "the list no longer exists" },
		reason_not_found = { es = "la lista ya no existe", en = "the list no longer exists" },
		reason_no_store = { es = "no hay un almacén de listas disponible", en = "the lists store is not available" },
		dock_no_room = {
			es = "No hay espacio para las listas a ese lado.",
			en = "There is no room for the lists on that side.",
		},
	})
end

local function T(key, ...)
	return Agio.Strings.T("quickbuy", key, ...)
end

local function Trim(s)
	return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Fold(s)
	return Trim(s):lower()
end

local function Toast(text, kind, duration)
	if Agio.Kit and Agio.Kit.Notify then
		Agio.Kit.Notify(text, kind or "info", duration or 4)
	end
end

local function Model()
	return Agio.MODULES.BuyLists
end

local function Transfer()
	return Agio.MODULES.BuyListsTransfer
end

local function Api()
	return Agio.AH.Api
end

local function KeyOf(id)
	return Api().KeyString(Api().MakeItemKey(id, 0, 0))
end

--- Name, quality and icon of an item from the catalogue, with a neutral fallback while it is not stored.
---@param id number
---@return table info { id, itemKey, key, name, quality, icon }
local function InfoOf(id)
	local rec = Agio.ItemCatalog and Agio.ItemCatalog.Get and Agio.ItemCatalog.Get(id) or nil
	local icon = rec and Agio.ItemInfo.ValidIcon(rec.icon) or nil
	-- The name is the one every reader gives (Agio.ItemInfo.Name starts with the same stored record).
	local name = Agio.ItemInfo.Name(id)
	return {
		id = id,
		itemKey = Api().MakeItemKey(id, 0, 0),
		key = KeyOf(id),
		name = name or ("#" .. tostring(id)),
		quality = rec and rec.quality or 1,
		icon = (icon and icon ~= 0) and icon or K.FALLBACK_ICON,
	}
end

local function NameOf(id)
	return InfoOf(id).name
end

--- Browse mode: an item is listed only with its name. A name that is not loaded is asked here, and the window is drawn again
--- when the client answers (ITEM_INFO_LOADED), so no "#id" row shows in the browse mode.
local function Listed(id)
	if Agio.ItemInfo.Name(id) ~= nil then
		return true
	end
	Agio.ItemInfo.Request(id)
	return false
end

local function Clamp(v, lo, hi)
	local n = tonumber(v) or lo
	return math.max(lo, math.min(hi, n))
end

local function Room(v)
	if type(v) == "number" and v > 0 then
		return v
	end
	return nil
end

local function SetShownIf(f, on)
	if f then
		f:SetShown(on and true or false)
	end
end

local function IndexOf(array, value)
	for i = 1, #array do
		if array[i] == value then
			return i
		end
	end
	return nil
end

local function IsFavorites(node)
	return Model().IsFavorites(node)
end

--- Every item id of a list, its root and its groups, each once: the order of the refresh and the suggestion filter.
---@param list table
---@return number[] ids
local function ItemIdsOfList(list)
	local out, seen = {}, {}
	local function Add(container)
		if type(container) ~= "table" or type(container.items) ~= "table" then
			return
		end
		for i = 1, #container.items do
			local id = container.items[i].id
			if id and not seen[id] then
				seen[id] = true
				out[#out + 1] = id
			end
		end
	end
	Add(list)
	if type(list) == "table" and type(list.groups) == "table" then
		for i = 1, #list.groups do
			Add(list.groups[i])
		end
	end
	return out
end

--- The items of a list, root and groups, each once (the model's count, shared with the rows).
local function CountOf(list)
	return Model().CountOf(list)
end

local function TopListOf(node)
	if not node then
		return nil
	end
	local lists = Model().GetLists()
	for i = 1, #lists do
		if lists[i] == node then
			return lists[i]
		end
		for j = 1, #lists[i].groups do
			if lists[i].groups[j] == node then
				return lists[i]
			end
		end
	end
	return nil
end

-- ---------------------------------------------------------------------------
-- Frame shared by the functions below (set by Build)
-- ---------------------------------------------------------------------------

local F = {}
local RefuseNameText, ReasonText
---@type any
local frame = nil
local built = false
local ui = {}
local activeNode = nil -- the active top-level list (session; saved by its stable id)
local collapsed = setmetatable({}, { __mode = "k" }) -- group -> true when collapsed (session)
local secPool, rowPool = {}, {}
local entries = {}
local contentH, scrollPx = 0, 0
local drawnRows, drawnSections = {}, {}
local prices = Agio.PriceFeed.Live() -- item key -> cheapest live price read in the open house (copper): the core's one map
local progress = nil -- { done, total } of the refresh on screen
local hits = {} -- catalogue suggestions of the search text (not in the active list)
local suggestionFontVersion = 0 -- bumped on every text refresh, so the open suggestions cut their names again
local sugFit = { w = -1, font = -1 } -- the suggestion box width and font version last cut into the names
local searchText = ""
local order = "" -- "", "name", "price" or "mkt" (saved in the window layout; manual keeps stored order)
local currentId = nil -- item highlighted in the list (session, synchronized with the Buy tab selection)
local lastRefreshAt = nil -- GetTime of the last completed refresh (session)
local dockPref = "right" -- preferred side of the Auction House (saved as dockSide)
local placedSide = nil -- side the window is on now
local minimized = false -- the window is rolled into its strip (saved as minimized; default open)
local expandedW = K.DEFAULT_W -- the width the window has when open (saved as w; the strip width is not kept)
---@type AgioQuickRoller
local roller -- QuickBuyDock roller of the width (built with the window)
---@type AgioQuickDrag
local dragger -- QuickBuyDock drag that moves the window to the other side (built with the window)
local stripPending = false -- a roll ended minimised while a drag holds the title bar: the strip shows when the drag ends
local hookedAH = setmetatable({}, { __mode = "k" })
local layoutToken = 0
local counts = { render = 0, placement = 0 }
local refresh = nil
local refreshAgain = false
local drawing = false
local nameRefreshArmed = false
local eventsRegistered = false

local function BrowseOn()
	return Agio.AH ~= nil and type(Agio.AH.IsBrowse) == "function" and Agio.AH.IsBrowse() == true
end

---@return AHFrameWindow|nil
local function AHFrame()
	return _G.AgioAHFrame --[[@as AHFrameWindow|nil]]
end

--- The active list: the one the player picked, else the first list of the store (the fixed Favorites list).
local function ActiveList()
	local lists = Model().GetLists()
	if activeNode then
		for i = 1, #lists do
			if lists[i] == activeNode then
				return activeNode
			end
		end
		if type(activeNode) == "table" and type(activeNode.id) == "string" then
			for i = 1, #lists do
				if lists[i].id == activeNode.id then
					activeNode = lists[i]
					return activeNode
				end
			end
		end
	end
	activeNode = lists[1]
	return activeNode
end

--- The item the Buy tab has selected, read live (the prototype's ah.item): nil when the Buy tab has none, so no row is marked.
local function CurrentItemId()
	local AH = Agio.UI and Agio.UI.AHFrame
	if AH and type(AH.GetBuyItemId) == "function" then
		currentId = AH.GetBuyItemId()
	end
	return currentId
end

-- ---------------------------------------------------------------------------
-- Prices and refresh
-- ---------------------------------------------------------------------------

--- The entries of the refresh: every item of the active list (its root and groups), once, each with the key of its price.
--- The refresh covers the active list only, so the button, its tooltip and the count of the window agree.
local function RefreshRows()
	local out, seen = {}, {}
	local list = ActiveList()
	if not list then
		return out
	end
	local ids = ItemIdsOfList(list)
	for i = 1, #ids do
		local id = ids[i]
		if not seen[id] then
			seen[id] = true
			local info = InfoOf(id)
			out[#out + 1] = { key = info.key, itemKey = info.itemKey, id = id, name = info.name, quality = info.quality, icon = info.icon }
		end
	end
	return out
end

--- The price keys of the active list (its groups and its own items): the refresh answers them first.
local function ActiveKeys()
	local keys = {}
	local list = ActiveList()
	if not list then
		return keys
	end
	local ids = ItemIdsOfList(list)
	for i = 1, #ids do
		keys[KeyOf(ids[i])] = true
	end
	return keys
end

--- Starts a refresh of every price, the active list first. While another run holds the client the request waits and starts by
--- itself; a refresh on screen takes the next one when it ends.
F.StartRefresh = function(why)
	if not refresh then
		return
	end
	if BrowseOn() then
		Agio.Log("info", K.LOG, "refresh.refused_browse", "Quick buy list price refresh not started: the window is in browse mode", {
			why = why,
		})
		if why == "button" then
			Toast(T("refresh_refused_browse"), "info")
		end
		return
	end
	if refresh.IsRunning() then
		refreshAgain = true
		return
	end
	local rows = RefreshRows()
	if #rows == 0 then
		if why == "button" then
			Toast(T("refresh_empty"), "info")
		end
		return
	end
	local result, reason = refresh.StartWhenFree(Agio.MODULES.PriceRefresh.Entries(rows, nil), "quick", { firstKeys = ActiveKeys() })
	Agio.Log("debug", K.LOG, "refresh.request", "Quick buy list price refresh requested", {
		why = why, result = result == false and "refused" or result, reason = reason,
	})
	F.UpdateStatus()
end

local function OnRefreshClick()
	local list = ActiveList()
	if not list then
		return
	end
	if BrowseOn() then
		F.StartRefresh("button")
		return
	end
	if #ItemIdsOfList(list) == 0 then
		Toast(T("refresh_empty"), "info")
		return
	end
	if refresh and refresh.IsRunning() then
		refresh.Stop("restart")
	end
	F.StartRefresh("button")
end

local function ReplaceRefresh()
	return Agio.MODULES.PriceRefresh.New({
		owner = "quick",
		now = function() return _G.GetTime and _G.GetTime() or 0 end,
		after = function(sec, fn)
			if _G.C_Timer and type(_G.C_Timer.After) == "function" then
				_G.C_Timer.After(sec, fn)
			end
		end,
		send = function(itemKeys) return Agio.AH.Query.SearchItemKeys(itemKeys) end,
		apply = function(entry, copper)
			Agio.PriceFeed.Publish({ [entry.key] = copper }, "refresh")
		end,
		guard = function()
			local scanner = Agio.AuctionScanner
			local status = scanner and scanner.GetFullScanStatus and scanner.GetFullScanStatus() or nil
			if status and status.state ~= "idle" then
				return "fullscan"
			end
			local sniper = Agio.MODULES.SniperEngine
			if sniper and sniper.IsActive and sniper.IsActive() then
				return "sniper"
			end
			if Agio.MODULES.PriceRefresh.IsRunning("buy") then
				return "buy_tab"
			end
			if Agio.MODULES.PriceRefresh.IsRunning("deals") then
				return "deals"
			end
			if Agio.MODULES.PriceRefresh.IsRunning("sell") then
				return "sell_tab"
			end
			return nil
		end,
		waiting = function() return Agio.AH.Gate.HasWaitingUser() end,
		onProgress = function(done, total)
			-- The progress is in the status bar only: the rows are drawn again by their own price changes.
			progress = { done = done, total = total }
			F.UpdateStatus()
		end,
		onStop = function(reason)
			progress = nil
			if reason == "done" then
				lastRefreshAt = _G.GetTime and _G.GetTime() or 0
			end
			if refreshAgain and reason == "done" then
				refreshAgain = false
				F.StartRefresh("again")
				return
			end
			if reason ~= "done" then
				refreshAgain = false
			end
			F.Render()
		end,
	})
end

-- ---------------------------------------------------------------------------
-- Text helpers, icons and items
-- ---------------------------------------------------------------------------

local function OnItemInfoLoaded()
	if nameRefreshArmed or not frame or not frame:IsShown() or not _G.C_Timer then
		return
	end
	nameRefreshArmed = true
	_G.C_Timer.After(K.NAME_REFRESH_SEC, function()
		nameRefreshArmed = false
		if frame and frame:IsShown() then
			F.Render()
		end
	end)
end

-- The client's width of each price text, measured once. The cache is dropped when the font can change (a text size, a
-- variation or a language: see Build and the Theme listeners) and when the window hides, so it never outlives the window's
-- session. A fallback or a 0 is never kept, and an empty text costs no client call.
local priceWidths = {}
local priceWidthCount = 0

local function DropPriceWidths()
	priceWidths = {}
	priceWidthCount = 0
end

---@param text string
---@return number width pixels, 0 for an empty or unmeasured text
local function MeasurePrice(text)
	if text == nil or text == "" then
		return 0
	end
	local known = priceWidths[text]
	if known then
		return known
	end
	ui.measure:SetText(text)
	local width = Text.Measure(ui.measure, nil)
	ui.measure:SetText("")
	if type(width) == "number" and width > 0 then
		if priceWidthCount >= K.PRICE_CACHE_MAX then
			DropPriceWidths()
		end
		priceWidths[text] = width
		priceWidthCount = priceWidthCount + 1
		return width
	end
	return 0
end

local cols = { priceW = 48, pctW = K.PCT_W }
local offs = { price = -(K.MORE_RIGHT + K.ICON_SLOT + K.COL_GAP) - K.PCT_W - K.COL_GAP - K.PRICE_DX, pct = -(K.MORE_RIGHT + K.ICON_SLOT + K.COL_GAP) }

local function MeasureColumns(maxPrice)
	cols.pctW = K.PCT_W
	cols.priceW = math.max(maxPrice or 0, 42) + 2
	offs.pct = -(K.MORE_RIGHT + K.ICON_SLOT + K.COL_GAP)
	offs.price = offs.pct - cols.pctW - K.COL_GAP - K.PRICE_DX
end

local function NameRight()
	return offs.price - cols.priceW - K.COL_GAP
end

local function PriceFigures(key)
	local PE = Agio.PriceEngine
	local copper, _, tag = PE.GetReference(key, { house = Agio.AH.GetOpenHouseKey() })
	local lowest = tag == "lowest" and copper or nil
	local live = prices[key] ~= nil
	local known = live or lowest ~= nil
	local shown = known and Agio.MODULES.ListPrices.Shown({ key = key, minPrice = lowest }, prices) or 0
	local marketCopper, _, marketTag = PE.GetReference(key, { market = true, house = Agio.AH.GetOpenHouseKey() })
	local ref = marketTag == "typical" and marketCopper or nil
	return shown, known, live, ref
end

local function StampItem(e)
	local shown, known, live, ref = PriceFigures(KeyOf(e.id))
	local info = InfoOf(e.id)
	e.quality = e.quality or info.quality
	e.name = e.name or info.name
	e.shown = shown
	e.known = known
	e.dim = not live
	e.ratio = (known and shown > 0 and type(ref) == "number" and ref > 0) and (shown / ref * 100) or nil
	if not known then
		e.priceText = "…"
		e.pctText = ""
	else
		e.priceText = shown > 0 and Agio.Money.FormatCompact(shown) or ""
		e.pctText = Agio.MODULES.OfferColumns.FormatPctColor(shown, ref) or ""
	end
	return MeasurePrice(e.priceText)
end

local function OrderValue(e, key)
	if key == "name" then
		local matcher = Agio.ItemMatch
		local name = e.kind == "term" and tostring(e.name or "") or tostring(e.name or "")
		return matcher and matcher.Normalize(name) or Fold(name)
	end
	if e.kind == "term" then
		return nil
	end
	if key == "price" then
		return (e.known and e.shown and e.shown > 0) and e.shown or nil
	end
	if key == "mkt" then
		return e.ratio
	end
	return nil
end

--- Sorts the entries of one container's run by the chosen order. Manual keeps the stored order; items without a value
--- go last; ties keep their stored order.
---
--- While a price refresh runs the prices change in place: each record keeps the value it was ordered by, and the list is ordered
--- once, when the refresh ends.
F.orderKept = { key = nil, values = setmetatable({}, { __mode = "k" }) }
local function OrderEntries(list, key)
	if not key or key == "" or #list < 2 then
		return list
	end
	local kept = F.orderKept
	if kept.key ~= key then
		kept.key, kept.values = key, setmetatable({}, { __mode = "k" })
	end
	local holding = refresh ~= nil and refresh.IsRunning()
	local decorated = {}
	for i = 1, #list do
		local record = list[i].record
		local value = nil
		if holding then
			value = kept.values[record]
		end
		if value == nil then
			value = OrderValue(list[i], key) or false
			kept.values[record] = value
		end
		decorated[i] = { e = list[i], i = i, v = value or nil }
	end
	table.sort(decorated, function(a, b)
		local av, bv = a.v, b.v
		if av == nil and bv == nil then
			return a.i < b.i
		end
		if av == nil then
			return false
		end
		if bv == nil then
			return true
		end
		if av ~= bv then
			return av < bv
		end
		return a.i < b.i
	end)
	local out = {}
	for i = 1, #decorated do
		out[i] = decorated[i].e
	end
	return out
end

-- ---------------------------------------------------------------------------
-- Search and suggestions
-- ---------------------------------------------------------------------------

local function SuggestionsShown()
	return searchText ~= "" and #hits > 0
end

local function SuggestionBoxWidth()
	local w = ui.sug:GetWidth() or 0
	return w > 0 and w or 280
end

--- The client's frame profiler in milliseconds (debugprofilestop), the unit of the Agio.Log durations. GetTime moves in
--- seconds only between frames, so it cannot time a search inside one.
local function Now()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return ((_G.GetTime and _G.GetTime()) or 0) * 1000
end

-- The suggestion block: the window of the rows (sugOffset), the header text, the true total and the browse index wait.
local sugOffset = 0 -- the first row shown is hits[sugOffset + 1] (session; reset when the text or the active list changes)
local sugFor = nil -- { text, list } the offset belongs to
local sugHeaderText = "" -- the header of the open suggestions, cut again by FitSuggestionHeader
local sugTotal = 0 -- every match after the exclusions; hits holds at most K.SEARCH_LIMIT of them
local sugPrewarm = false -- the browse index prewarm is asked for a search (one request until it is ready)
local DrawSuggestions, OnSugWheel, RefreshSuggestionsIfShown, FillSuggestions

--- True when two lists are the same one (the same table, or the same id).
local function SameList(a, b)
	if a == b then
		return true
	end
	return type(a) == "table" and type(b) == "table" and a.id ~= nil and a.id == b.id
end

-- Cuts one suggestion's name to its room at the suggestion box width; the full name is kept so a later width or font
-- change can cut it again without searching the catalogue again.
local function FitSuggestionRow(row, width)
	local hit = row._hit
	local info = hit and hit.id and InfoOf(hit.id) or nil
	local name = info and info.name or row._fullName or row._name:GetText()
	row._fullName = name
	Text.Fit(row._name, name, Room(width - 120))
end

--- The header of the suggestions cut to the room left of its counter, so the two never overlap (Text.Fit).
local function FitSuggestionHeader()
	local room = SuggestionBoxWidth() - 20
	if ui.sugCount:IsShown() then
		room = room - (ui.sugCount:GetStringWidth() or 0) - 8
	end
	Text.Fit(ui.sugHeader, sugHeaderText, Room(room))
end

-- Cuts the names of the open suggestions again when the box width or the text size changed; repeated reports of the
-- same width and text size do nothing. A change of size or text never searches the catalogue again.
local function RefitSuggestions()
	if not SuggestionsShown() then
		return
	end
	local w = SuggestionBoxWidth()
	if math.abs(w - sugFit.w) <= 0.5 and sugFit.font == suggestionFontVersion then
		return
	end
	sugFit.w, sugFit.font = w, suggestionFontVersion
	FitSuggestionHeader()
	for i = 1, #ui.sugRows do
		local row = ui.sugRows[i]
		if row and row:IsShown() then
			FitSuggestionRow(row, w)
		end
	end
end

--- The ids a list holds at its root and in its groups, as a set: one walk per search, where ListHasItem would scan the
--- list for each candidate. The same places ListHasItem looks at.
---@param list table
---@return table<integer, boolean>
local function ListIdSet(list)
	local set = {}
	local function Add(container)
		if type(container) ~= "table" or type(container.items) ~= "table" then
			return
		end
		for i = 1, #container.items do
			local id = tonumber(container.items[i].id)
			if id then
				set[id] = true
			end
		end
	end
	Add(list)
	if type(list.groups) == "table" then
		for i = 1, #list.groups do
			Add(list.groups[i])
		end
	end
	return set
end

--- The suggestions of the search text for an active list: the sellable items of the catalogue (its stored names, and the
--- browse index's names not stored yet) that are not in the list, ranked by ItemCatalog.SearchSellable. Returns the hits
--- (at most K.SEARCH_LIMIT), the true total, and the browse index when it is built (nil: no market rank yet).
---@param active table
---@return table[] hits
---@return integer total
---@return table|nil index
local function SearchSuggestions(active)
	local catalog = Agio.ItemCatalog
	if not (catalog and type(catalog.SearchSellable) == "function") then
		return {}, 0, nil
	end
	local BI = Agio.MODULES.BrowseIndex
	local index = BI and BI.Peek and BI.Peek() or nil
	local inList = ListIdSet(active)
	---@type fun(id: integer): boolean|nil
	local known = nil
	if index then
		known = function(id)
			return index.byId[id] ~= nil
		end
	end
	local shown, total = catalog.SearchSellable(searchText, {
		limit = K.SEARCH_LIMIT,
		exclude = function(id) return inList[id] == true end,
		isKnown = known,
		extra = index and index.entries or nil,
	})
	return shown or {}, total or 0, index
end

--- One suggestion row of the box (its widgets are built once; the hit it shows is set by DrawSuggestions).
---@param i integer
---@return table row
local function CreateSuggestionRow(i)
	local row = CreateFrame("Button", nil, ui.sug)
	---@cast row AgioQuickSugRow
	row:SetHeight(K.SUG_ROW_H)
	row:RegisterForClicks("LeftButtonUp")
	row._plus = row:CreateTexture(nil, "ARTWORK")
	row._plus:SetSize(12, 12)
	row._plus:SetPoint("LEFT", row, "LEFT", 8, 0)
	Agio.Theme.Icons.Bind(row._plus, "plus", "acc")
	row._ico = row:CreateTexture(nil, "ARTWORK")
	row._ico:SetSize(18, 18)
	row._ico:SetPoint("LEFT", row._plus, "RIGHT", 6, 0)
	row._ico:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	row._name = Text.Create(row, "cell")
	row._name:SetPoint("LEFT", row._ico, "RIGHT", 6, 0)
	row._name:SetJustifyH("LEFT")
	row._name:SetWordWrap(false)
	row._price = Text.Create(row, "text")
	row._price:SetPoint("RIGHT", row, "RIGHT", -8, 0)
	row._price:SetJustifyH("RIGHT")
	row._price:SetWordWrap(false)
	row:SetScript("OnClick", function()
		local hit = row._hit
		if hit then
			F.AddSuggestion(hit.id)
		end
	end)
	row:EnableMouseWheel(true)
	row:SetScript("OnMouseWheel", OnSugWheel)
	ui.sugRows[i] = row
	return row
end

--- Draws the open suggestions from sugOffset: the rows hits[sugOffset + 1 .. sugOffset + K.SUGGEST_LIMIT], the counter
--- ("1–5 / 51", only when the total is over the rows shown) and the box height. Draws only: no search.
---@param active table|nil the active list (its name is the header)
DrawSuggestions = function(active)
	local label = active and Model().LabelOf(active) or ""
	local show = SuggestionsShown()
	sugHeaderText = T("suggest_header", label)
	ui.sug:SetShown(show)
	for i = 1, #ui.sugRows do
		ui.sugRows[i]:Hide()
	end
	if not show then
		ui.sugCount:Hide()
		ui.sug._height = 0
		return
	end
	local first = sugOffset
	local count = math.min(K.SUGGEST_LIMIT, #hits - first)
	for i = 1, count do
		local hit = hits[first + i]
		local row = ui.sugRows[i] or CreateSuggestionRow(i)
		row._hit = hit
		local info = InfoOf(hit.id)
		row._ico:SetTexture(info.icon)
		local cr, cg, cb = Theme.QualityColor(info.quality or 1)
		row._name:SetTextColor(cr, cg, cb, 1)
		row._fullName = info.name
		FitSuggestionRow(row, SuggestionBoxWidth())
		local shown, known = PriceFigures(info.key)
		row._price:SetText(known and shown > 0 and Agio.Money.FormatCompact(shown) or "")
		row:ClearAllPoints()
		row:SetPoint("TOPLEFT", ui.sug, "TOPLEFT", 0, -(K.SUG_HEADER_H + (i - 1) * K.SUG_ROW_H))
		row:SetPoint("RIGHT", ui.sug, "RIGHT", 0, 0)
		row:Show()
	end
	if sugTotal > K.SUGGEST_LIMIT then
		ui.sugCount:SetText(string.format("%d–%d / %d", first + 1, first + count, sugTotal))
		ui.sugCount:Show()
	else
		ui.sugCount:Hide()
	end
	FitSuggestionHeader()
	sugFit.w, sugFit.font = SuggestionBoxWidth(), suggestionFontVersion
	ui.sug._height = K.SUG_PAD + K.SUG_HEADER_H + count * K.SUG_ROW_H + K.SUG_PAD
end

--- Moves the window of the suggestions by `step` rows (clamped to the hits). Only the rows are drawn again.
---@param step integer
local function ScrollSuggestions(step)
	if not SuggestionsShown() then
		return
	end
	local maxOffset = math.max(0, #hits - K.SUGGEST_LIMIT)
	local nextOffset = math.max(0, math.min(maxOffset, sugOffset + step))
	if nextOffset == sugOffset then
		return
	end
	sugOffset = nextOffset
	DrawSuggestions(ActiveList())
end

-- One wheel notch moves one row; the box and its rows take the wheel, so the list under them does not scroll.
OnSugWheel = function(_, delta)
	ScrollSuggestions(delta > 0 and -1 or 1)
end

--- Asks for the browse index once while a search waits for it: its ready event draws the suggestions again.
local function EnsureSuggestionIndex()
	local BI = Agio.MODULES.BrowseIndex
	if sugPrewarm or not (BI and BI.Peek and BI.StartPrewarm) or BI.Peek() ~= nil then
		return
	end
	sugPrewarm = true
	BI.StartPrewarm(function()
		sugPrewarm = false
		RefreshSuggestionsIfShown()
	end)
end

--- Searches again and draws again the open suggestions (the browse index is ready, or its names arrived). Nothing when the
--- window is hidden, rolled into its strip or has no search text.
RefreshSuggestionsIfShown = function()
	if not (frame and frame:IsShown()) or minimized or searchText == "" then
		return
	end
	FillSuggestions()
	F.Render()
end

--- Searches the suggestions of the search text and draws them. The offset (the window of the rows) is kept while the text
--- and the active list stay; a new text or list starts at the first row.
FillSuggestions = function()
	local active = ActiveList()
	local t0 = Now()
	if not sugFor or sugFor.text ~= searchText or not SameList(sugFor.list, active) then
		sugOffset = 0
	end
	sugFor = { text = searchText, list = active }
	hits, sugTotal = {}, 0
	local index = nil
	if searchText ~= "" and active then
		hits, sugTotal, index = SearchSuggestions(active)
		Agio.Log("debug", K.LOG, "suggest", "Quick buy list suggestions searched", {
			total = sugTotal, shown = math.min(K.SUGGEST_LIMIT, #hits), reachable = #hits, indexed = index ~= nil,
		}, Now() - t0)
	end
	sugOffset = math.max(0, math.min(math.max(0, #hits - K.SUGGEST_LIMIT), sugOffset))
	DrawSuggestions(active)
	if searchText ~= "" and active and not index then
		EnsureSuggestionIndex()
	end
end
F.FillSuggestions = FillSuggestions

local function ClearSearch()
	searchText = ""
	if ui.search and ui.search.GetText and ui.search:GetText() ~= "" then
		ui.search:SetText("")
	end
	hits = {}
	F.FillSuggestions()
end

F.SetSearch = function(text)
	searchText = Trim(text or "")
	hits = {}
	scrollPx = 0
	F.FillSuggestions()
	F.Render()
end

F.AddSuggestion = function(id)
	local active = ActiveList()
	if not active or not id then
		return
	end
	if Model().ListHasItem(active, id) then
		local name = NameOf(id)
		Toast(T("duplicate", name, Model().LabelOf(active)), "warn")
		return
	end
	local name = NameOf(id)
	local snap = F.Snap(T("undo_add_item", name))
	local ok, why = Model().AddItem(active, id)
	if not ok then
		Toast(T("add_failed"), "warn")
		Agio.Log("debug", K.LOG, "add.refused", "Quick buy list add refused", { itemID = id, reason = why })
		return
	end
	F.Commit(snap)
	Toast(T("item_added", name, Model().LabelOf(active)), "success", 2)
	ClearSearch()
	F.EmitListsChanged()
	F.Render()
end

-- ---------------------------------------------------------------------------
-- Title bar, dock arrow and menus
-- ---------------------------------------------------------------------------

--- The minimise chevron points to the Auction House (docked right: left, docked left: right): it folds the window
--- towards it. The strip's chevron points away from the Auction House, and a click opens the window.
local function UpdateMinimiseButton()
	if not ui.minBtn then
		return
	end
	local side = placedSide or dockPref
	ui.minBtn._tooltip = T("tip_minimise")
	local icon = side == "right" and "chevron_left" or "chevron_right"
	if ui.minBtn._icon then
		Theme.Icons.Bind(ui.minBtn._icon, icon)
	end
	if ui.minBtn._glowTex then
		Theme.Icons.Bind(ui.minBtn._glowTex, icon)
	end
	Theme.Icons.Bind(ui.stripChev, side == "right" and "chevron_right" or "chevron_left", "muted")
end

--- The minimised strip: the number of items of the active list (the chevron is set by UpdateMinimiseButton). The strip
--- has no word; its tooltip is "Show lists".
F.UpdateStrip = function()
	if not ui.strip then
		return
	end
	local active = ActiveList()
	ui.stripCount:SetText(tostring(active and CountOf(active) or 0))
	ui.strip._tooltip = T("tip_show")
end

--- Which of the two views is on screen: the body (title bar, search, rows, status) or the strip. A minimised window
--- shows the strip only. While the window rolls, the view is hidden (HideContentForRoll) and drawn when the roll ends.
local function ShowChrome(expanded)
	frame.titleBar:SetShown(expanded)
	frame.footer:SetShown(expanded)
	ui.search:SetShown(expanded)
	ui.refreshBtn:SetShown(expanded)
	ui.orderBar:SetShown(expanded)
	ui.box:SetShown(expanded)
	if not expanded then
		ui.sug:Hide()
	end
	if frame._grip then
		frame._grip:SetShown(expanded)
	end
	ui.strip:SetShown(not expanded)
	if frame then
		Theme.Text.OnContainerShown(frame)
	end
end

--- Hides every part of the view while the window rolls: only its frame and border change size. The window is never
--- clipped, because the client keeps a clip area after a roll and cut the window after a move. RollEnded draws the view
--- again at its final width (a window hidden mid-roll shows it again when it opens: RestoreLayout).
local function HideContentForRoll()
	local parts = { frame.titleBar, frame.footer, ui.search, ui.refreshBtn, ui.orderBar, ui.box, ui.sug, frame._grip, ui.strip }
	for i = 1, 9 do
		if parts[i] then
			parts[i]:Hide()
		end
	end
end

--- Whether a press is held on a grip that is actually shown (a hidden frame never receives its OnMouseUp).
---@return boolean
local function ActivePressOnShownGrip()
	if not (dragger and dragger.IsPressed()) then
		return false
	end
	local grab = dragger.Grab and dragger.Grab() or nil
	return grab ~= nil and grab:IsShown() == true
end

--- Keeps the window and its chrome in a valid state after every drag, roll and placement: minimised it is the 44 px
--- strip (the strip shown, the body hidden) and open it shows the body at its open width. A press left on a hidden
--- grip, or a pending strip left over, can never block that. Repairs are logged at info with the state found.
---@param reason string "drag", "roll" or "placement"
local function EnsureDockState(reason)
	if not (frame and built) or (roller and roller.IsRunning()) then
		return
	end
	local widthFound = frame:GetWidth() or 0
	local stripFound = ui.strip ~= nil and ui.strip:IsShown() == true
	local barFound = ui.bar ~= nil and ui.bar:IsShown() == true
	local bodyFound = ui.box ~= nil and ui.box:IsShown() == true
	local pressedFound = dragger ~= nil and dragger.IsPressed() == true
	local grab = pressedFound and dragger.Grab and dragger.Grab() or nil
	local pressGripShown = grab ~= nil and grab:IsShown() == true
	local pendingFound = stripPending
	---@type string[]|nil
	local repaired = nil
	local function Repaired(field, value)
		if not repaired then
			repaired = {}
		end
		repaired[#repaired + 1] = field .. "=" .. tostring(value)
	end

	if minimized then
		local activeStripPress = grab == ui.strip and pressGripShown
		local activeTitleBarDrag = pendingFound and grab == ui.bar and pressGripShown
		if not activeTitleBarDrag then
			if pressedFound and not activeStripPress then
				if dragger and dragger.Cancel then
					dragger.Cancel()
				end
				Repaired("press", grab and "on_shown_grip" or "on_hidden_grip")
			end
			if pendingFound then
				stripPending = false
				Repaired("stripPending", true)
			end
			if not stripFound or barFound or bodyFound then
				ShowChrome(false)
				Repaired("chrome", "open")
			end
		end
	else
		if pressedFound and not pressGripShown then
			if dragger and dragger.Cancel then
				dragger.Cancel()
			end
			Repaired("press", "on_hidden_grip")
		end
		if pendingFound then
			stripPending = false
			Repaired("stripPending", true)
		end
		if stripFound or not barFound or not bodyFound then
			ShowChrome(true)
			Repaired("chrome", "strip")
		end
	end
	local wantedWidth = minimized and Dock.STRIP_W or expandedW
	local checkWidth
	if minimized then
		checkWidth = not stripPending and math.abs(widthFound - wantedWidth) > 0.5
	elseif reason == "roll" then
		checkWidth = math.abs(widthFound - wantedWidth) > 0.5
	else
		-- During a resize of the open window, do not undo a valid width before OnSizeChanged updates expandedW.
		checkWidth = widthFound < K.MIN_W - 0.5 or widthFound > K.MAX_W + 0.5
	end
	if checkWidth then
		frame:SetWidth(wantedWidth)
		Repaired("width", widthFound)
	end
	if repaired then
		Agio.Log("info", K.LOG, "window.state_repaired", "Quick buy list state repaired", {
			reason = reason,
			minimized = minimized,
			widthFound = widthFound,
			expectedWidth = wantedWidth,
			stripShown = stripFound,
			titleBarShown = barFound,
			bodyShown = bodyFound,
			press = pressedFound,
			gripShown = pressGripShown,
			stripPending = pendingFound,
			rollerRunning = roller and roller.IsRunning() == true or false,
			repairs = table.concat(repaired, ","),
		})
	end
end
F.EnsureDockState = EnsureDockState

F.LayoutTitleBar = function()
	if not ui.listName then
		return
	end
	local active = ActiveList()
	local bar = ui.bar
	local barW = bar:GetWidth() or 0
	if barW <= 0 and frame then
		barW = frame:GetWidth() or 0
	end
	-- The Listas button sizes to its label (label + chevron + paddings).
	-- The Listas button is the prototype's .bt.sm: its label, a 2 px gap and the chevron, with 9 px on each side.
	local labelW = Text.Measure(ui.listsBtn._label, 0) or 0
	local listsW = labelW + K.LIST_PAD + K.LIST_GAP + K.LIST_CHEV + K.LIST_PAD
	ui.listsBtn:SetSize(listsW, K.LIST_H)
	ui.listsBtn._label:ClearAllPoints()
	ui.listsBtn._label:SetPoint("LEFT", ui.listsBtn, "LEFT", K.LIST_PAD, 0)
	ui.listsBtn._chev:ClearAllPoints()
	ui.listsBtn._chev:SetPoint("RIGHT", ui.listsBtn, "RIGHT", -K.LIST_PAD, 0)
	ui.listsBtn:ClearAllPoints()
	ui.listsBtn:SetPoint("RIGHT", bar, "RIGHT", ui.leftOfMin, Theme.TitleBar.ContentY())
	local star = active and IsFavorites(active) or false
	-- The Agio logo, then the star (for Favorites) and the list name, as in the prototype's title.
	-- Where the variation writes its titles at the left, the group starts at the bar's padding.
	local logoX = Theme.Enum("tla") == "left" and K.LOGO_X_LEFT or K.LOGO_X
	ui.logo:ClearAllPoints()
	ui.logo:SetPoint("LEFT", bar, "LEFT", logoX, Theme.TitleBar.ContentY())
	local starX = logoX + K.LOGO_SIZE + K.LOGO_GAP
	ui.titleStar:SetShown(star)
	ui.titleStar:ClearAllPoints()
	ui.titleStar:SetPoint("LEFT", bar, "LEFT", starX, Theme.TitleBar.ContentY())
	local left = star and (starX + K.STAR_SIZE + K.STAR_GAP) or starX
	ui.listName:ClearAllPoints()
	ui.listName:SetPoint("LEFT", bar, "LEFT", left, Theme.TitleBar.ContentY() + K.NAME_DY)
	local rightOffset = (ui.leftOfMin or -28) - listsW - K.NAME_GAP
	local room = barW + rightOffset - left
	local full = active and Model().LabelOf(active) or ""
	if Theme.Enum("tt") == "upper" then
		full = Text.Upper(full)
	end
	Text.Fit(ui.listName, full, Room(math.max(K.NAME_MIN_LABEL, room)))
	ui.listName:SetJustifyH("LEFT")
	ui.listName:SetWordWrap(false)
	UpdateMinimiseButton()
end

-- ---------------------------------------------------------------------------
-- Body: entries, rows and group sections
-- ---------------------------------------------------------------------------

local function ShowRowTip(row)
	local e = row._entry
	if not e then
		return
	end
	if e.kind == "term" then
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" then
			tip:SetOwner(row, "ANCHOR_LEFT")
			tip:SetText(T("tip_unresolved"))
			tip:Show()
		end
		return
	end
	if e.id and Agio.Kit and type(Agio.Kit.ShowItemTooltip) == "function" then
		Agio.Kit.ShowItemTooltip(row, InfoOf(e.id))
	end
end

local function HideTip()
	if Agio.Kit and type(Agio.Kit.HideItemTooltip) == "function" then
		Agio.Kit.HideItemTooltip()
	end
end

-- The selected item is tinted with its accent bar, as a selected list row (OfferGrid.PaintListRow).
local function SetRowBackground(row, selected)
	Agio.UI.OfferGrid.PaintListRow(row, nil, selected)
end

-- Item drag: the whole target group (its header and every visible row) is highlighted while an item is over any
-- row or the header; dropping anywhere in it adds the item to that group (or moves it there from another place).
local dragHoverContainer = nil
local CanDropOnContainer, DropOnContainer

local function PaintDragHighlight(frame, on)
	local bg = frame and frame._dragBg
	if not bg then
		return
	end
	if on then
		local acc = Theme.Token("acc")
		Theme.Tint(bg, "fill", acc[1], acc[2], acc[3], 0.22)
		bg:Show()
	else
		bg:Hide()
	end
end

local function ApplyDragHighlights()
	for i = 1, #drawnSections do
		local sec = drawnSections[i]
		PaintDragHighlight(sec, dragHoverContainer ~= nil and sec._node == dragHoverContainer)
	end
	for i = 1, #drawnRows do
		local d = drawnRows[i]
		PaintDragHighlight(d.row, dragHoverContainer ~= nil and d.entry and d.entry.container == dragHoverContainer)
	end
end

local function SetDragHoverContainer(container)
	if dragHoverContainer == container then
		return
	end
	dragHoverContainer = container
	ApplyDragHighlights()
end
F.SetDragHoverContainer = SetDragHoverContainer

local function TargetContainerOf(frame)
	if frame._dropIsSection then
		local node = frame._node
		if frame._kind == "group" and node and node.unresolved ~= true then
			return node
		end
		return nil
	end
	local e = frame._entry
	if e and e.container and e.container.unresolved ~= true then
		return e.container
	end
	return nil
end

local function BindDropTarget(frame)
	local Drag = Agio.UI and Agio.UI.ItemDrag
	if not (Drag and type(Drag.RegisterTarget) == "function") then
		return
	end
	Drag.RegisterTarget(frame, {
		accept = function(itemId, source)
			return CanDropOnContainer(TargetContainerOf(frame), itemId, source)
		end,
		drop = function(itemId, source)
			DropOnContainer(TargetContainerOf(frame), itemId, source)
		end,
		hover = function(_, on, ok)
			local container = TargetContainerOf(frame)
			if on and ok and container then
				SetDragHoverContainer(container)
			elseif not on and container and dragHoverContainer == container then
				SetDragHoverContainer(nil)
			end
		end,
	})
end

local function ApplyRowHover(row)
	-- The more button belongs to an item or a text row only; the empty placeholder never shows it.
	local on = row._hovered == true and (row._kind == "item" or row._kind == "term")
	SetShownIf(row._more, on)
	if row._kind == "newgroup" then
		Text.Apply(row._name, row._hovered == true and "text" or "dim", K.SIZE_TEXT)
	end
end

local function ApplySectionHover(sec)
	local show = sec._hovered == true and sec._kind == "group"
	SetShownIf(sec._more, show)
end

local function NewRow()
	local row = CreateFrame("Button", nil, ui.box)
	---@cast row AgioQuickItemRow
	row:SetHeight(K.ROW_H)
	row:RegisterForClicks("LeftButtonUp")
	-- A list row: its stripe, its hover and its selection (OfferGrid), under the icon and the texts.
	Agio.UI.OfferGrid.BindListRow(row, true)
	row._dragBg = row:CreateTexture(nil, "BORDER")
	row._dragBg:SetAllPoints(row)
	row._dragBg:Hide()
	-- The item icon (.ico): its border takes the quality colour.
	row._icoBox = CreateFrame("Frame", nil, row)
	row._icoBox:SetSize(K.ROW_ICON, K.ROW_ICON)
	row._ico = row._icoBox:CreateTexture(nil, "ARTWORK")
	row._ico:SetPoint("TOPLEFT", 1, -1)
	row._ico:SetPoint("BOTTOMRIGHT", -1, 1)
	row._ico:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	Theme.PaintItemIcon(row._icoBox, nil, row._ico)
	-- The plus icon of the "Nuevo grupo" line that closes the list.
	row._plus = row:CreateTexture(nil, "ARTWORK")
	row._plus:SetSize(12, 12)
	row._plus:SetPoint("LEFT", row, "LEFT", K.EDGE, 0)
	Agio.Theme.Icons.Bind(row._plus, "plus", "acc")
	row._plus:Hide()
	row._q = Text.Create(row, "warn", 12)
	row._q:SetSize(22, 22)
	row._q:SetJustifyH("CENTER")
	row._q:SetJustifyV("MIDDLE")
	row._q:SetText("?")
	row._q:Hide()
	row._name = Text.Create(row, "cell")
	row._name:SetJustifyH("LEFT")
	row._name:SetWordWrap(false)
	row._price = Text.Create(row, "text")
	row._price:SetJustifyH("RIGHT")
	row._price:SetWordWrap(false)
	row._pct = Text.Create(row, "colhead")
	row._pct:SetJustifyH("RIGHT")
	row._pct:SetWordWrap(false)
	local more = Agio.Kit.CreateIgnoreButton(row, K.ICON_SLOT, T("tip_more"), function(self)
		F.OpenRowMenu(self._row or row)
	end, { iconName = "dots", iconSize = 12, restAlpha = 0.55 })
	---@cast more AgioQuickMoreButton
	row._more = more
	row._more._row = row
	row._more:SetPoint("RIGHT", row, "RIGHT", -K.MORE_RIGHT, 0)
	row._more:Hide()
	row._refresh = ApplyRowHover
	if Agio.UI and Agio.UI.ItemDrag then
		-- Item rows are draggable into a group: the source keeps the place the row belongs to.
		Agio.UI.ItemDrag.BindSource(row, function(self)
			local e = self._entry
			if e and e.kind == "item" and e.id and e.container then
				return e.id, { kind = "list", container = e.container, frame = self }
			end
			return nil
		end)
	end
	-- The favorite ribbon at the icon's corner (Comprar's, FavoriteRibbon): on the Favoritos list only (DrawRow). A press on it
	-- toggles the favorite and never starts the row's drag, as it is a child button.
	Agio.UI.FavoriteRibbon.Create(row)
	row._favBtn:SetPoint("CENTER", row._icoBox, "TOPLEFT", 6, -6)
	row._favBtn:SetFrameLevel(row:GetFrameLevel() + 3)
	row._favBtn:SetScript("OnClick", function()
		local e = row._entry
		if e and e.kind == "item" then
			Agio.UI.FavoriteRibbon.Toggle(e)
		end
	end)
	Agio.UI.FavoriteRibbon.HookHover(row, { row._icoBox })
	BindDropTarget(row)
	row:SetScript("OnClick", function(self)
		local e = self._entry
		local Drag = Agio.UI and Agio.UI.ItemDrag
		if e and e.kind == "newgroup" then
			F.OpenNewGroup()
			return
		end
		if e and e.kind == "item" and not (Drag and Drag.JustDragged and Drag.JustDragged()) then
			F.LoadItem(e.id)
		end
	end)
	row:SetScript("OnEnter", function(self)
		self._hovered = true
		ApplyRowHover(self)
		ShowRowTip(self)
	end)
	row:SetScript("OnLeave", function(self)
		if not self:IsMouseOver() then
			self._hovered = false
			ApplyRowHover(self)
		end
		HideTip()
	end)
	return row
end

local function NewSection()
	local sec = CreateFrame("Button", nil, ui.box)
	---@cast sec AgioQuickSection
	sec:SetHeight(K.SECTION_H)
	sec:RegisterForClicks("LeftButtonUp")
	Theme.Paint(sec, "section_header")
	sec._dragBg = sec:CreateTexture(nil, "BORDER")
	sec._dragBg:SetAllPoints(sec)
	sec._dragBg:Hide()
	sec._dropIsSection = true
	BindDropTarget(sec)
	sec._chev = sec:CreateTexture(nil, "ARTWORK")
	sec._chev:SetSize(12, 12)
	sec._chev:SetPoint("LEFT", sec, "LEFT", K.EDGE, 0)
	Agio.Theme.Icons.Bind(sec._chev, "chevron_right", "muted")
	sec._label = Text.Create(sec, "section")
	sec._label:SetJustifyH("LEFT")
	sec._label:SetWordWrap(false)
	sec._count = Text.Create(sec, "muted")
	sec._count:SetJustifyH("LEFT")
	sec._count:SetWordWrap(false)
	local secMore = Agio.Kit.CreateIgnoreButton(sec, K.ICON_SLOT, T("tip_group_more"), function(self)
		F.OpenGroupMenu(sec._node, self)
	end, { iconName = "dots", iconSize = 12, restAlpha = 0.55 })
	---@cast secMore AgioQuickMoreButton
	sec._more = secMore
	sec._more:SetPoint("RIGHT", sec, "RIGHT", -K.EDGE, 0)
	sec._more:Hide()
	sec._refresh = ApplySectionHover
	sec:SetScript("OnClick", function(self)
		if self._kind == "group" and self._node then
			F.ToggleCollapse(self._node)
		end
	end)
	sec:SetScript("OnEnter", function(self)
		self._hovered = true
		ApplySectionHover(self)
	end)
	sec:SetScript("OnLeave", function(self)
		if not self:IsMouseOver() then
			self._hovered = false
			ApplySectionHover(self)
		end
	end)
	return sec
end

local function PlaceBody(f, e, viewH)
	local top = e.y - scrollPx
	local cut = 0
	if top < 0 then
		cut = -top
		top = 0
	end
	local h = e.h - cut
	if viewH and viewH > 0 then
		h = math.min(h, viewH - top)
	end
	h = math.max(1, h)
	f:ClearAllPoints()
	f:SetPoint("TOPLEFT", ui.box, "TOPLEFT", 0, -top)
	f:SetPoint("TOPRIGHT", ui.box, "TOPRIGHT", -K.BAR_INSET, -top)
	f:SetHeight(h)
end

local function DrawSection(sec, e, width)
	sec._node = e.node
	sec._kind = e.secKind
	local unresolved = e.secKind == "unresolved"
	local node = e.node
	local labelFull = Text.Upper(Model().LabelOf(node))
	local open = (not unresolved) and (collapsed[node] ~= true or searchText ~= "")
	sec._open = open or unresolved or false
	Text.Apply(sec._label, unresolved and "warn" or "section", K.SIZE_DIM)
	Text.Apply(sec._count, unresolved and "warn" or "muted", K.SIZE_DIM)
	SetShownIf(sec._chev, not unresolved)
	if not unresolved then
		Agio.Theme.Icons.Bind(sec._chev, open and "chevron_down" or "chevron_right", "muted")
	end
	local left = K.EDGE + (unresolved and 0 or 18)
	local right = K.EDGE + K.ICON_SLOT + 6
	local countText = tostring(e.count or 0)
	sec._count:SetText(countText)
	local countW = Text.Measure(sec._count, 0) or 0
	local room = width - left - right - countW - 6
	sec._label:ClearAllPoints()
	sec._label:SetPoint("LEFT", sec, "LEFT", left, 0)
	Text.Fit(sec._label, labelFull, Room(room))
	local labelW = Text.Measure(sec._label, 0) or 0
	sec._count:ClearAllPoints()
	sec._count:SetPoint("LEFT", sec, "LEFT", left + labelW + 6, 0)
	sec._more:SetShown(false)
	sec._more:SetScript("OnClick", function(self)
		if not unresolved and sec._node then
			F.OpenGroupMenu(sec._node, self)
		end
	end)
	sec._more._tooltip = T("tip_group_more")
	ApplySectionHover(sec)
end

local HideRowParts

local function DrawRow(row, e, width)
	HideRowParts(row)
	row._entry = e
	row._kind = e.kind
	-- Only the empty group line wraps its name (pooled rows keep the setting of the last row they drew).
	row._name:SetWordWrap(e.kind == "empty")
	-- The favorite ribbon shows on the item rows of the Favoritos list only, filled (every row there is a favorite).
	local onFavorites = e.kind == "item" and IsFavorites(ActiveList()) == true
	Agio.UI.FavoriteRibbon.Update(row, onFavorites and Agio.UI.FavoriteRibbon.IsFavorite(e) or false, onFavorites)
	local selected = e.kind == "item" and currentId == e.id
	SetRowBackground(row, selected == true)
	if e.kind == "item" then
		row._q:Hide()
		row._icoBox:Show()
		local info = InfoOf(e.id)
		row._icoBox:ClearAllPoints()
		row._icoBox:SetPoint("LEFT", row, "LEFT", K.ROW_PAD, 0)
		Theme.PaintItemIcon(row._icoBox, e.quality)
		row._ico:SetTexture(info.icon)
		row._name:ClearAllPoints()
		row._name:SetPoint("LEFT", row._icoBox, "RIGHT", K.NAME_GAP, -1)
		row._name:SetPoint("RIGHT", row, "RIGHT", NameRight(), -1)
		Text.Apply(row._name, "cell", K.SIZE_CELL)
		Text.SetItalic(row._name, false)
		Text.Fit(row._name, e.name or "", Room(width + NameRight() - (K.EDGE + K.ROW_ICON + K.COL_GAP)))
		local cr, cg, cb = Theme.QualityColor(e.quality or 1)
		row._name:SetTextColor(cr, cg, cb, 1)
		row._price:ClearAllPoints()
		row._price:SetPoint("RIGHT", row, "RIGHT", offs.price, 0)
		row._price:SetWidth(cols.priceW)
		Text.Apply(row._price, e.dim and "dim" or "text", K.SIZE_TEXT)
		row._price:SetText(e.priceText or "")
		row._pct:ClearAllPoints()
		row._pct:SetPoint("RIGHT", row, "RIGHT", offs.pct, -1)
		row._pct:SetWidth(cols.pctW)
		row._pct:SetText(e.pctText or "")
		row._price:Show()
		row._pct:Show()
		row._more._row = row
		row._more:SetShown(false)
	elseif e.kind == "newgroup" then
		row._plus:Show()
		row._name:ClearAllPoints()
		row._name:SetPoint("LEFT", row, "LEFT", K.EDGE + 18, 0)
		row._name:SetPoint("RIGHT", row, "RIGHT", -K.EDGE, 0)
		Text.Apply(row._name, "dim", K.SIZE_TEXT)
		Text.SetItalic(row._name, false)
		Text.Fit(row._name, T("menu_new_group"), Room(width - K.EDGE * 2 - 18))
	elseif e.kind == "empty" then
		row._icoBox:Hide()
		row._q:Hide()
		row._name:ClearAllPoints()
		row._name:SetPoint("LEFT", row, "LEFT", K.EDGE + 24, 0)
		row._name:SetPoint("RIGHT", row, "RIGHT", -K.EDGE, 0)
		Text.Apply(row._name, "dim", K.SIZE_DIM)
		Text.SetItalic(row._name, false)
		-- Wrapped, not cut: the whole text (with «Mover a») shows on up to two lines, and it follows the language.
		Text.SetComposed(row._name, function() return T(e.textKey or "group_empty") end)
		row._price:Hide()
		row._pct:Hide()
		row._more:SetShown(false)
	else
		row._icoBox:Hide()
		row._q:Show()
		row._q:ClearAllPoints()
		row._q:SetPoint("LEFT", row, "LEFT", K.EDGE - 2, 0)
		row._name:ClearAllPoints()
		row._name:SetPoint("LEFT", row, "LEFT", K.EDGE + 26, 0)
		row._name:SetPoint("RIGHT", row, "RIGHT", offs.price - (cols.priceW or 0) - K.COL_GAP, 0)
		Text.Apply(row._name, "dim", K.SIZE_DIM)
		Text.SetItalic(row._name, true)
		Text.Fit(row._name, tostring(e.name or ""), Room(width + NameRight() - (K.EDGE + 26)))
		row._price:ClearAllPoints()
		row._price:SetPoint("RIGHT", row, "RIGHT", offs.price, 0)
		row._price:SetWidth(cols.priceW)
		Text.Apply(row._price, "dim", K.SIZE_DIM)
		row._price:SetText("—")
		row._pct:ClearAllPoints()
		row._pct:SetPoint("RIGHT", row, "RIGHT", offs.pct, -1)
		row._pct:SetWidth(cols.pctW)
		row._pct:SetText("")
		row._price:Show()
		row._pct:Show()
		row._more._row = row
		row._more:SetShown(false)
	end
	ApplyRowHover(row)
end

function HideRowParts(row)
	row._icoBox:Hide()
	row._q:Hide()
	row._plus:Hide()
	row._name:ClearAllPoints()
	row._name:SetPoint("LEFT", row, "LEFT", K.EDGE, 0)
	row._name:SetText("")
	row._name:Show()
	row._price:Hide()
	row._pct:Hide()
	row._more:Hide()
end

-- ---------------------------------------------------------------------------
-- The inline name of a new group (owner, 2026-12-24): "Nuevo grupo" turns its own line at the end of the list into a
-- field. Enter creates the group, Escape closes only the field, and losing the focus creates it when a name was typed
-- (cancels it when empty). The field is one frame, kept across redraws, so its text and focus survive a price update.
-- ---------------------------------------------------------------------------

local groupDraft = nil -- { list = node, reveal = true|nil } while the field is open (session); its text is in the field
local groupField = nil -- the one EditBox of the inline name, built once with the window

--- Cuts a text to `max` characters (a character of several bytes is never split). Spaces typed inside are kept.
---@param text string
---@param max number
---@return string
local function CutChars(text, max)
	local count = 0
	for i = 1, #text do
		local b = text:byte(i)
		if b < 0x80 or b >= 0xC0 then -- the first byte of a character
			count = count + 1
			if count > max then
				return text:sub(1, i - 1)
			end
		end
	end
	return text
end

--- The line that adds a group at the end of the list (BuildEntries), nil when the list shows none.
local function GroupLineEntry()
	for i = 1, #entries do
		if entries[i].kind == "newgroup" then
			return entries[i]
		end
	end
	return nil
end

--- Closes the inline field. The draft is cleared first, so the focus loss of the closing field creates nothing.
local function CloseGroupField()
	local field = groupField
	groupDraft = nil
	if field then
		field:ClearFocus()
		field:SetText("")
		field:Hide()
	end
end

local function NewGroupField()
	if groupField then
		return groupField
	end
	local field = Theme.Fields.CreateEditBox(ui.box, { height = K.SECTION_H, placeholder = T("group_name_placeholder") })
	-- Escape and Enter are this field's own: the base Escape of the field (ClearFocus) is replaced by the close below.
	field:SetScript("OnEscapePressed", function()
		F.CancelNewGroup()
	end)
	field:SetScript("OnEnterPressed", function()
		F.FinishNewGroup("enter")
	end)
	field:SetScript("OnEditFocusGained", function(self)
		Theme.Paint(self, "field", { focus = true })
	end)
	field:SetScript("OnEditFocusLost", function(self)
		Theme.Paint(self, "field", { focus = false })
		F.FinishNewGroup("blur")
	end)
	field:HookScript("OnTextChanged", function(self, userInput)
		if userInput then
			local text = self:GetText() or ""
			local cut = CutChars(text, Model().NAME_MAX)
			if cut ~= text then
				self:SetText(cut)
				self:SetCursorPosition(#cut)
			end
		end
	end)
	field:Hide()
	groupField = field
	return field
end

--- The place of the field: the line that adds a group, or on Favorites (no such line) the end of the list, under its
--- empty text when it has none. Returns the top (content coordinates) and the height.
---@return number y
---@return number h
local function GroupSlot()
	local line = GroupLineEntry()
	if line then
		return line.y, line.h
	end
	local y = contentH
	if #entries == 0 and ui.emptyBody then
		y = math.max(y, K.EDGE * 2 + math.ceil(ui.emptyBody:GetHeight() or 0))
	end
	return y, K.SECTION_H
end

--- A new line opens with the whole field in view: the list scrolls to the line when it is partly out of view.
---@param viewH number
local function RevealGroupLine(viewH)
	if not groupDraft or not groupDraft.reveal then
		return
	end
	groupDraft.reveal = nil
	local y, h = GroupSlot()
	if y < scrollPx then
		scrollPx = y
	end
	if y + h > scrollPx + viewH then
		scrollPx = y + h - viewH
	end
end

--- Puts the field on its place. A search hides the line, so the field closes with it.
local function PlaceGroupField()
	if not groupDraft then
		return
	end
	if searchText ~= "" then
		CloseGroupField()
		return
	end
	local y, h = GroupSlot()
	local field = NewGroupField()
	field:ClearAllPoints()
	field:SetPoint("TOPLEFT", ui.box, "TOPLEFT", K.EDGE, -(y - scrollPx))
	field:SetPoint("TOPRIGHT", ui.box, "TOPRIGHT", -K.EDGE, -(y - scrollPx))
	field:SetHeight(h)
	field:Show()
end

local function DrawBody()
	local boxH = ui.box:GetHeight() or 0
	local viewH = boxH > 0 and boxH or K.VIEW_FALLBACK_PX
	local width = ui.box:GetWidth() or 0
	local bodyH = contentH
	if groupDraft and not GroupLineEntry() then
		-- Favorites has no line of its own for the field: the open field adds its height, so the list can scroll to it.
		local y, h = GroupSlot()
		bodyH = y + h
	end
	local maxOff = math.max(0, bodyH - viewH)
	RevealGroupLine(viewH)
	scrollPx = Clamp(scrollPx, 0, maxOff)
	ui.scroll:Update(bodyH, viewH, scrollPx)
	for i = 1, #secPool do
		secPool[i]:Hide()
	end
	for i = 1, #rowPool do
		rowPool[i]:Hide()
	end
	drawnRows, drawnSections = {}, {}
	local secIdx, rowIdx = 0, 0
	for i = 1, #entries do
		local e = entries[i]
		if e.y + e.h > scrollPx and e.y < scrollPx + viewH then
			if e.kind == "section" then
				secIdx = secIdx + 1
				local sec = secPool[secIdx]
				if not sec then
					sec = NewSection()
					secPool[secIdx] = sec
				end
				PlaceBody(sec, e, viewH)
				DrawSection(sec, e, width)
				sec:Show()
				drawnSections[#drawnSections + 1] = sec
			elseif not (e.kind == "newgroup" and groupDraft) then
				rowIdx = rowIdx + 1
				local row = rowPool[rowIdx]
				if not row then
					row = NewRow()
					rowPool[rowIdx] = row
				end
				PlaceBody(row, e, viewH)
				Agio.UI.OfferGrid.PaintListRow(row, rowIdx % 2 == 0)
				DrawRow(row, e, width)
				row:Show()
				drawnRows[#drawnRows + 1] = { row = row, entry = e }
			end
		end
	end
	local drawn = {}
	for i = 1, #drawnRows do
		drawn[i] = { row = drawnRows[i].row, key = drawnRows[i].entry.record }
	end
	F.orderFade = F.orderFade or Agio.UI.OfferGrid.NewOrderFade()
	F.orderFade.Drawn(table.concat({ tostring(ActiveList()), tostring(order), searchText, math.floor(scrollPx) }, "|"), drawn)
	PlaceGroupField()
	ApplyDragHighlights()
end

F.Draw = function()
	if drawing or not built then
		return
	end
	drawing = true
	Agio.SafeCall(K.LOG, "draw", DrawBody)
	drawing = false
end

local function UpdateEmpty()
	local active = ActiveList()
	local text = nil
	local searching = searchText ~= ""
	local hasRows, hasNewGroup = false, false
	for i = 1, #entries do
		if entries[i].kind == "item" or entries[i].kind == "term" or entries[i].kind == "section" then
			hasRows = true
		elseif entries[i].kind == "newgroup" then
			hasNewGroup = true
		end
	end
	if not active then
		text = nil
	elseif not hasRows then
		if searching then
			local ready = Agio.ItemCatalog and type(Agio.ItemCatalog.IsIndexReady) == "function"
				and Agio.ItemCatalog.IsIndexReady()
			if SuggestionsShown() then
				text = T("search_not_in_list")
			elseif not ready and #searchText >= 2 then
				text = T("search_loading")
			else
				text = T("search_none")
			end
		elseif IsFavorites(active) then
			text = T("empty_favorites")
		else
			text = T("empty_list")
		end
	end
	ui.empty:SetShown(text ~= nil)
	if text then
		-- The icon follows the kind of empty: search, Favorites or a plain list. The "Nuevo grupo" line, when the
		-- list has one, stays at the bottom and the block centres in the room above it.
		local icon = searching and "search" or (IsFavorites(active) and "favorite" or "lists")
		Agio.Theme.Icons.Bind(ui.emptyIcon, icon, "muted")
		ui.emptyText:SetText(text)
		ui.empty:ClearAllPoints()
		ui.empty:SetPoint("TOPLEFT", ui.box, "TOPLEFT", 0, 0)
		ui.empty:SetPoint("BOTTOMRIGHT", ui.box, "BOTTOMRIGHT", 0, hasNewGroup and -K.SECTION_H or 0)
		local w = math.max(40, (ui.box:GetWidth() or 0) - 2 * K.EMPTY_PAD)
		ui.emptyText:SetWidth(w)
		ui.emptyBody:SetSize(w, K.EMPTY_ICON + K.EMPTY_GAP + math.ceil(ui.emptyText:GetStringHeight() or 0))
	end
end

--- Builds the entries of the active list: root items first, then every visible group in stored order (empty groups draw
--- their header and the empty text when open), then the unresolved group when it has records. Each container is filtered
--- by the shared ItemMatch search and ordered by the chosen order (manual keeps the stored order).
---@return table[] rows
---@return number maxPrice pixels
local function BuildEntries()
	local out = {}
	K.ROW_H = Theme.Num("rowh") or 34
	K.WHEEL_PX = K.ROW_H * 2
	local maxPrice = 0
	local active = ActiveList()
	if not active then
		return out, maxPrice
	end
	local searching = searchText ~= ""
	local matcher = Agio.ItemMatch
	local function Collect(container)
		local candidates = {}
		for i = 1, #(container.items or {}) do
			local rec = container.items[i]
			if rec.id then
				if not (BrowseOn() and not Listed(rec.id)) then
					local info = InfoOf(rec.id)
					candidates[#candidates + 1] = { rec = rec, name = info.name or "", isItem = true }
				end
			else
				candidates[#candidates + 1] = { rec = rec, name = tostring(rec.term or ""), isItem = false }
			end
		end
		local matched = searching and matcher.FilterWide(candidates, searchText, function(c, parts, allowFuzzy)
			return matcher.MatchesWide(c.name, parts, allowFuzzy)
		end) or candidates
		local rows = {}
		for i = 1, #matched do
			local c = matched[i]
			if c.isItem then
				local e = { kind = "item", id = c.rec.id, record = c.rec, container = container, name = c.name, h = K.ROW_H }
				maxPrice = math.max(maxPrice, StampItem(e))
				rows[#rows + 1] = e
			else
				rows[#rows + 1] = { kind = "term", record = c.rec, container = container, name = c.name, h = K.ROW_H }
			end
		end
		return OrderEntries(rows, order)
	end
	local function AppendRows(rows)
		for i = 1, #rows do
			out[#out + 1] = rows[i]
		end
	end
	-- The list's own items (no header).
	AppendRows(Collect(active))
	-- The groups (one level), unresolved last.
	local unresolved = nil
	for i = 1, #active.groups do
		local g = active.groups[i]
		if g.unresolved == true then
			unresolved = g
		else
			local rows = Collect(g)
			local open = collapsed[g] ~= true or searching
			if not (searching and #rows == 0) then
				out[#out + 1] = { kind = "section", node = g, secKind = "group", count = #g.items, h = K.SECTION_H }
				if open then
					if #rows == 0 and not searching then
						-- Two lines at the narrowest window (the text is wrapped, not cut): the row is one item row high.
						out[#out + 1] = { kind = "empty", textKey = "group_empty", container = g, h = K.ROW_H }
					else
						AppendRows(rows)
					end
				end
			end
		end
	end
	if unresolved then
		local rows = Collect(unresolved)
		if #rows > 0 then
			out[#out + 1] = { kind = "section", node = unresolved, secKind = "unresolved", count = #rows, h = K.SECTION_H }
			AppendRows(rows)
		end
	end
	-- The last line adds a group, so the player sees that the list takes more of them. Favorites has no such line, and a
	-- search shows matches only.
	if not searching and not IsFavorites(ActiveList()) then
		out[#out + 1] = { kind = "newgroup", h = K.SECTION_H }
	end
	return out, maxPrice
end

-- The geometry the last full render drew with: the frame, its title bar and the body box. The next-frame pass draws again
-- only when it differs, or when no render has run since the window was shown.
local drawnGeom = { frameW = 0, frameH = 0, barW = 0, boxW = 0, boxH = 0 }
local drawnValid = false
local geomNow = { frameW = 0, frameH = 0, barW = 0, boxW = 0, boxH = 0 }

local function ReadGeometry(g)
	g.frameW = frame:GetWidth() or 0
	g.frameH = frame:GetHeight() or 0
	g.barW = ui.bar and (ui.bar:GetWidth() or 0) or 0
	g.boxW = ui.box:GetWidth() or 0
	g.boxH = ui.box:GetHeight() or 0
	return g
end

local function GeometryChanged()
	if not drawnValid then
		return true
	end
	local g = ReadGeometry(geomNow)
	return g.frameW ~= drawnGeom.frameW or g.frameH ~= drawnGeom.frameH or g.barW ~= drawnGeom.barW
		or g.boxW ~= drawnGeom.boxW or g.boxH ~= drawnGeom.boxH
end

F.Render = function()
	if not built then
		return
	end
	counts.render = counts.render + 1
	currentId = CurrentItemId()
	F.UpdateStrip()
	if minimized then
		-- Minimised: no row is drawn and no body is laid out; the next render (the opening) reads the geometry again.
		entries = {}
		contentH = 0
		drawnValid = false
		F.Draw()
		return
	end
	-- The anchors of the body come first, so this render reads the box it draws in (one LayoutMain per render).
	F.LayoutMain()
	ReadGeometry(drawnGeom)
	drawnValid = true
	local rows, maxPrice = BuildEntries()
	entries = rows
	MeasureColumns(maxPrice)
	UpdateEmpty()
	-- A list with no rows shows its empty text at the top: the "Nuevo grupo" line goes under it.
	local y = 0
	if #entries == 1 and entries[1].kind == "newgroup" then
		-- The line sits at the bottom of the body, and never above the end of the empty text.
		y = math.max(K.EDGE * 2 + math.ceil(ui.emptyBody:GetHeight() or 0), (ui.box:GetHeight() or 0) - entries[1].h)
	end
	for i = 1, #entries do
		entries[i].y = y
		y = y + entries[i].h
	end
	contentH = y
	F.LayoutTitleBar()
	F.UpdateOrderBar()
	F.UpdateStatus()
	F.Draw()
end

--- Draws again only when the geometry changed since the last render (a size change of the window or its body).
--- While the window rolls or is minimised its size changes are not a reason to draw: the roll end draws once.
F.RenderIfGeometryChanged = function()
	if built and not minimized and not (roller and roller.IsRunning()) and GeometryChanged() then
		F.Render()
	end
end

F.ToggleCollapse = function(node)
	if collapsed[node] then
		collapsed[node] = nil
	else
		collapsed[node] = true
	end
	F.Render()
end

local function CountText(n)
	if n == 1 then
		return T("count_one")
	end
	return T("count_many", n)
end

-- The order menu's texts are shared with the Buy item list header (Agio.MODULES.ItemListSort, the "ahorder" strings).
local function OrderLabel()
	return Agio.MODULES.ItemListSort.OrderText(order)
end

-- An order-menu key stored in the layout; an unknown value reads as Manual.
local function SanitizeOrder(value)
	if type(value) ~= "string" then
		return ""
	end
	local keys = Agio.MODULES.ItemListSort.ORDERS
	for i = 1, #keys do
		if keys[i] == value then
			return value
		end
	end
	return ""
end

F.UpdateOrderBar = function()
	if not ui.countLabel then
		return
	end
	local active = ActiveList()
	local n = active and CountOf(active) or 0
	ui.countLabel:SetText(CountText(n))
	ui.orderBtn._label:SetText(OrderLabel())
	local w = (Text.Measure(ui.orderBtn._label, 0) or 0) + K.ORDER_GAP + K.ORDER_CHEV
	ui.orderBtn:SetSize(w, K.ORDER_BAR_H)
	ui.orderBtn._label:ClearAllPoints()
	ui.orderBtn._label:SetPoint("LEFT", ui.orderBtn, "LEFT", 0, 0)
	ui.orderBtn._chev:ClearAllPoints()
	ui.orderBtn._chev:SetPoint("RIGHT", ui.orderBtn, "RIGHT", 0, 0)
	ui.orderBtn:ClearAllPoints()
	ui.orderBtn:SetPoint("RIGHT", ui.orderBar, "RIGHT", 0, 0)
end

F.OpenOrderMenu = function()
	---@type any[]
	local items = { { header = Agio.Strings.T("ahorder", "order_header") } }
	local keys = Agio.MODULES.ItemListSort.ORDERS
	for i = 1, #keys do
		local key = keys[i]
		items[#items + 1] = {
			label = Agio.MODULES.ItemListSort.OrderText(key),
			active = order == key,
			onClick = function()
				order = key
				scrollPx = 0
				F.PersistLayout()
				F.Render()
			end,
		}
	end
	Theme.Menu.Show(ui.orderBtn, items)
end

F.UpdateStatus = function()
	if not ui.status then
		return
	end
	local text
	if refresh and refresh.IsRunning() and progress then
		text = T("refresh_progress", progress.done or 0, progress.total or 0)
	elseif refresh and refresh.IsWaiting() then
		local total = #RefreshRows()
		text = T("refresh_progress", 0, total)
	elseif not lastRefreshAt then
		text = T("status_last_scan")
	else
		local now = _G.GetTime and _G.GetTime() or 0
		local minutes = math.floor((now - lastRefreshAt) / 60 + 0.5)
		if minutes < 1 then
			text = T("status_now")
		else
			text = T("status_minutes", minutes)
		end
	end
	ui.status:SetText(text)
end

-- ---------------------------------------------------------------------------
-- Layout
-- ---------------------------------------------------------------------------

F.LayoutMain = function()
	if not built then
		return
	end
	local barH = Theme.TitleBar.Bottom()
	ui.searchTop = -(barH + K.SEARCH_TOP)
	ui.refreshBtn:ClearAllPoints()
	ui.refreshBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -K.MARGIN, ui.searchTop - (K.SEARCH_H - K.ICON_BTN) / 2)
	ui.search:ClearAllPoints()
	ui.search:SetPoint("TOPLEFT", frame, "TOPLEFT", K.MARGIN, ui.searchTop)
	ui.search:SetPoint("RIGHT", ui.refreshBtn, "LEFT", -K.SEARCH_GAP, 0)
	local top = ui.searchTop - K.SEARCH_H - 6
	if SuggestionsShown() then
		local sugH = ui.sug._height or 0
		ui.sug:ClearAllPoints()
		ui.sug:SetPoint("TOPLEFT", frame, "TOPLEFT", K.MARGIN, top)
		ui.sug:SetPoint("RIGHT", frame, "RIGHT", -K.MARGIN, 0)
		ui.sug:SetHeight(sugH)
		ui.sug:Show()
		top = top - sugH - 6
	else
		ui.sug:Hide()
	end
	ui.orderBar:ClearAllPoints()
	ui.orderBar:SetPoint("TOPLEFT", frame, "TOPLEFT", K.BAR_PAD, top)
	ui.orderBar:SetPoint("RIGHT", frame, "RIGHT", -K.BAR_PAD, 0)
	ui.orderBar:SetHeight(K.ORDER_BAR_H)
	top = top - K.ORDER_BAR_H - 4
	ui.box:ClearAllPoints()
	ui.box:SetPoint("TOPLEFT", frame, "TOPLEFT", K.BOX_SIDE, top)
	ui.box:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -K.BOX_SIDE, K.FOOT_H)
	RefitSuggestions()
end

-- ---------------------------------------------------------------------------
-- Rows, sections and menus actions
-- ---------------------------------------------------------------------------

local function EmitListsChanged()
	if Agio.Events and type(Agio.Events.Emit) == "function" then
		Agio.Events.Emit("AH_LISTS_CHANGED")
	end
end
F.EmitListsChanged = function()
	EmitListsChanged()
end

--- The undo snapshot of an edit, taken before it runs with the active list. It is kept with Commit only when the edit
--- succeeds, so a refused edit leaves no "Deshacer" entry.
--- `deletes` is the id of the list the edit deletes, when it deletes one.
local function Snap(label, deletes)
	local active = ActiveList()
	return Transfer().Capture(label, active and active.id or nil, deletes)
end

local function Commit(snapshot)
	Transfer().Commit(snapshot)
end
F.Snap = Snap
F.Commit = Commit

F.LoadItem = function(id)
	if not id then
		return
	end
	local AH = Agio.UI and Agio.UI.AHFrame
	if not (AH and type(AH.ShowBuyItem) == "function") then
		Agio.Log("warn", K.LOG, "row.load.refused", "Quick buy list cannot load the item: the Auction House window is not built", {
			itemID = id,
		})
		return
	end
	local loaded = AH.ShowBuyItem(id, "lists") == true
	Agio.Log("info", K.LOG, "row.load", "Quick buy list loads an item in the Buy tab", { itemID = id, loaded = loaded })
	if loaded then
		currentId = id
		F.Draw()
	end
end

local function FindRecordAndContainer(list, id)
	if Model().HasItem(list, id) then
		for i = 1, #list.items do
			if list.items[i].id == id then
				return list.items[i], list
			end
		end
	end
	for i = 1, #list.groups do
		local g = list.groups[i]
		if Model().HasItem(g, id) then
			for j = 1, #g.items do
				if g.items[j].id == id then
					return g.items[j], g
				end
			end
		end
	end
	return nil, nil
end

local function RemoveRowEntry(row)
	local e = row._entry
	if not e then
		return
	end
	local active = TopListOf(e.container) or ActiveList()
	if not active then
		return
	end
	if e.kind == "term" then
		local snap = Snap(T("undo_remove_item", tostring(e.name or "")))
		if Model().RemoveRecord(e.container, e.record) then
			Commit(snap)
		end
	elseif e.kind == "item" then
		local name = e.name or NameOf(e.id)
		local snap = Snap(T("undo_remove_item", name))
		if Model().RemoveItemEverywhere(active, e.id) > 0 then
			Commit(snap)
		end
	else
		return
	end
	EmitListsChanged()
	F.Render()
end

local function MoveItemTo(id, target, source)
	local active = ActiveList()
	if not active then
		return
	end
	local from = source
	if not from then
		local _, container = FindRecordAndContainer(active, id)
		from = container
	end
	target = target or active
	if not from or from == target then
		return
	end
	local name = NameOf(id)
	local snap = Snap(T("undo_move_item", name))
	local ok, why = Model().MoveItem(from, target, id)
	if not ok then
		if why == "duplicate" then
			Toast(T("duplicate", name, Model().LabelOf(target)), "warn")
		else
			Toast(T("add_failed"), "warn")
		end
		return
	end
	Commit(snap)
	if target ~= active then
		collapsed[target] = nil
	end
	Toast(T("item_moved", Model().LabelOf(target)), "success", 2)
	EmitListsChanged()
	F.Render()
end
F.MoveItemTo = MoveItemTo

-- Whether an item may be dropped into `container`: a list root or one of its groups. A list source moves the item from
-- its current place; an item dragged from the Auction House is added to the group (or moved there when the active list
-- already holds it in another place).
CanDropOnContainer = function(container, itemId, source)
	local active = ActiveList()
	if not active or not container or container.unresolved == true then
		return false, "no_target"
	end
	local id = tonumber(itemId) or itemId
	if id == nil or type(container) ~= "table" or type(container.items) ~= "table" then
		return false, "no_target"
	end
	local from = type(source) == "table" and source.kind == "list" and source.container or nil
	if not from then
		local _, existing = FindRecordAndContainer(active, id)
		from = existing
	end
	if from == container then
		return false, "same"
	end
	if Model().HasItem(container, id) then
		return false, "duplicate"
	end
	return true, nil
end

DropOnContainer = function(container, itemId, source)
	local ok = CanDropOnContainer(container, itemId, source)
	if not ok then
		return
	end
	local active = ActiveList()
	local id = tonumber(itemId) or itemId
	local from = type(source) == "table" and source.kind == "list" and source.container or nil
	if not from then
		local _, existing = FindRecordAndContainer(active, id)
		from = existing
	end
	SetDragHoverContainer(nil)
	if from then
		MoveItemTo(id, container, from)
		return
	end
	local name = NameOf(id)
	local snap = Snap(T("undo_add_item", name))
	local added, why = Model().AddItem(container, id)
	if not added then
		if why == "duplicate" then
			Toast(T("duplicate", name, Model().LabelOf(container)), "warn")
		else
			Toast(T("add_failed"), "warn")
		end
		return
	end
	Commit(snap)
	if container ~= active then
		collapsed[container] = nil
	end
	Toast(T("item_added", name, Model().LabelOf(container)), "success", 2)
	EmitListsChanged()
	F.Render()
end

F.OpenRowMenu = function(row)
	local e = row._entry
	if not e then
		return
	end
	local active = ActiveList()
	if not active then
		return
	end
	if e.kind == "term" then
		Theme.Menu.Show(row._more, {
			{ label = T("menu_remove"), icon = "trash", onClick = function()
				RemoveRowEntry(row)
			end },
		})
		return
	end
	local id = e.id
	---@type any[]
	local items = {
		{ label = T("menu_find_ah"), icon = "search", onClick = function()
			F.LoadItem(id)
		end },
		{ label = T("menu_price_alert"), icon = "bell", onClick = function()
			F.AskPriceAlert(id)
		end },
	}
	local groups = {}
	for i = 1, #active.groups do
		local g = active.groups[i]
		if g.unresolved ~= true then
			groups[#groups + 1] = g
		end
	end
	if #groups > 0 then
		items[#items + 1] = "-"
		items[#items + 1] = { header = T("menu_move_to") }
		local currentGroup = nil
		for i = 1, #groups do
			local g = groups[i]
			local isCurrent = e.container == g
			if isCurrent then
				currentGroup = g
			end
			items[#items + 1] = {
				label = Model().LabelOf(g),
				icon = "grid",
				active = isCurrent,
				onClick = function()
					MoveItemTo(id, g, e.container)
				end,
			}
		end
		if currentGroup then
			items[#items + 1] = {
				label = T("menu_no_group"),
				icon = "list",
				onClick = function()
					MoveItemTo(id, active, e.container)
				end,
			}
		end
	end
	items[#items + 1] = "-"
	items[#items + 1] = { label = T("menu_remove"), icon = "trash", onClick = function()
		RemoveRowEntry(row)
	end }
	Theme.Menu.Show(row._more, items, { align = "right" })
end

F.OpenGroupMenu = function(group, anchor)
	if not group or group.unresolved == true then
		return
	end
	local active = ActiveList()
	if not active then
		return
	end
	Theme.Menu.Show(anchor or (ui.box), {
		{ label = T("menu_group_rename"), icon = "edit", onClick = function()
			F.AskRenameGroup(group)
		end },
		{ label = T("menu_group_delete"), icon = "trash", onClick = function()
			F.DeleteGroup(group)
		end },
	})
end

F.DeleteGroup = function(group)
	if not group or group.unresolved == true then
		return
	end
	local active = ActiveList()
	if not active then
		return
	end
	local name = Model().LabelOf(group)
	local snap = Snap(T("undo_delete_group", name))
	local ok, why = Model().DeleteNode(group)
	if not ok then
		Toast(RefuseNameText(why, name), "warn")
		return
	end
	Commit(snap)
	collapsed[group] = nil
	Toast(T("group_deleted", name), "info")
	EmitListsChanged()
	F.Render()
end

-- ---------------------------------------------------------------------------
-- Dialogs: names, delete, edit as text
-- ---------------------------------------------------------------------------

function RefuseNameText(reason, name)
	if reason == "duplicate" then
		return T("name_duplicate", name)
	elseif reason == "fixed" then
		return T("name_fixed")
	elseif reason == "not_found" then
		return T("name_gone")
	elseif reason == "too_deep" then
		return T("group_too_deep")
	elseif reason == "empty_name" then
		return T("name_empty")
	end
	return T("add_failed")
end

--- The message of a name the list or group cannot take: empty, the fixed name, or a label a sibling shows in either language
--- (the name and its names, issue #102). The store refuses the same names again on the save.
local function NameError(isList, node, name)
	local clean = Model().CleanName(name)
	if clean == "" then
		return T("name_empty")
	end
	if Model().IsFavoritesName(clean) or Model().IsUnresolvedName(clean) then
		return T("name_duplicate", clean)
	end
	local siblings = isList and Model().GetLists() or (ActiveList() and ActiveList().groups or {})
	if Model().NameClashes(siblings, clean, nil, node) then
		return T("name_duplicate", clean)
	end
	return nil
end

local function AskName(title, initial, okLabel, onSubmit)
	local function Open(value)
		Theme.Dialog.Prompt({
			title = title,
			value = value or "",
			placeholder = T("name_placeholder"),
			maxLetters = Model().NAME_MAX,
			ok = okLabel,
			cancel = T("btn_cancel"),
			onOk = function(v)
				if not onSubmit(v) then
					Open(v)
				end
			end,
		})
	end
	Open(initial or "")
end

F.NewList = function()
	AskName(T("title_new_list"), "", T("btn_create"), function(name)
		local err = NameError(true, nil, name)
		if err then
			Toast(err, "warn")
			return false
		end
		local snap = Snap(T("undo_new_list", name))
		local list, why = Model().CreateList(name, { strict = true })
		if not list then
			Toast(RefuseNameText(why, name), "warn")
			return false
		end
		Model().CreateGroup(list, T("default_group_name"), { strict = true })
		Commit(snap)
		activeNode = list
		collapsed[list] = nil
		ClearSearch()
		F.PersistLayout()
		Toast(T("list_created", Model().LabelOf(list)), "success", 2)
		EmitListsChanged()
		F.Render()
		return true
	end)
end

F.RenameList = function()
	local list = ActiveList()
	if not list or IsFavorites(list) then
		return
	end
	AskName(T("title_rename_list"), Model().LabelOf(list), T("btn_save"), function(name)
		local err = NameError(true, list, name)
		if err then
			Toast(err, "warn")
			return false
		end
		local old = Model().LabelOf(list)
		local snap = Snap(T("undo_rename_list", old))
		local ok, why = Model().RenameNode(list, name)
		if not ok then
			Toast(RefuseNameText(why, name), "warn")
			return false
		end
		Commit(snap)
		Toast(T("list_renamed", Model().LabelOf(list)), "success")
		F.PersistLayout()
		EmitListsChanged()
		F.Render()
		return true
	end)
end

--- "Nuevo grupo" (the line at the end of the list, and the lists menu): the name field opens on that line with the focus.
F.OpenNewGroup = function()
	local list = ActiveList()
	if not list then
		return
	end
	if groupDraft then
		NewGroupField():SetFocus()
		return
	end
	if searchText ~= "" then
		ClearSearch() -- a search hides the line: the menu entry shows the whole list again
	end
	groupDraft = { list = list, reveal = true }
	NewGroupField():SetText("")
	F.Render()
	NewGroupField():SetFocus()
end

--- Escape: closes the inline field only; the window stays open.
F.CancelNewGroup = function()
	if not groupDraft then
		return
	end
	CloseGroupField()
	F.Render()
end

--- Creates the group named in the inline field. Enter keeps a refused name in the field, to be fixed; a focus loss closes
--- the field with the toast. The name rules are the ones of the dialog before: trimmed, cut to NAME_MAX characters, no empty
--- name and no sibling with the same name. An empty name creates nothing.
---@param how "enter"|"blur"
F.FinishNewGroup = function(how)
	local draft = groupDraft
	if not draft then
		return
	end
	if how == "blur" and not (frame and frame:IsShown()) then
		CloseGroupField() -- the window is closing: the typed name is dropped
		return
	end
	if ActiveList() ~= draft.list then
		CloseGroupField() -- the list was deleted or replaced while the field was open: there is nowhere to add the group
		F.Render()
		return
	end
	local name = Model().CleanName(groupField and groupField:GetText() or "")
	if name == "" then
		CloseGroupField()
		F.Render()
		return
	end
	local err = NameError(false, nil, name)
	if err then
		Toast(err, "warn")
		if how == "blur" then
			CloseGroupField()
			F.Render()
		end
		return
	end
	local snap = Snap(T("undo_new_group", name))
	local group, why = Model().CreateGroup(draft.list, name, { strict = true })
	if not group then
		Toast(RefuseNameText(why, name), "warn")
		if how == "blur" then
			CloseGroupField()
			F.Render()
		end
		return
	end
	Commit(snap)
	collapsed[group] = nil
	Toast(T("group_created", Model().LabelOf(group)), "success")
	CloseGroupField()
	EmitListsChanged()
	F.Render()
end

local function Alerts()
	return Agio.MODULES.BuyAlerts
end

F.AskPriceAlert = function(id)
	local active = ActiveList()
	local alerts = Alerts()
	if not active or not id or not alerts then
		return
	end
	local name = NameOf(id)
	local current = Model().GetItemAlert(active, id)
	local example = alerts.FormatInput(105000)
	-- Sets or clears the alert and keeps one undo step when the value changed, so "Undo" never reverts it unnamed.
	local function Save(copper)
		local before = Model().GetItemAlert(active, id)
		local snap = Snap(T(copper and "undo_set_alert" or "undo_remove_alert", name))
		local ok, why = Model().SetItemAlert(active, id, copper)
		if not ok then
			Toast(RefuseNameText(why, name), "warn")
			return
		end
		if before ~= copper then
			Commit(snap)
		end
		if copper then
			Toast(T("alert_saved", name, Agio.Money.FormatCompact(copper)), "success")
		else
			Toast(T("alert_removed", name), "info")
		end
		EmitListsChanged()
		F.Render()
	end
	local function Open(initial, problem)
		local body = T("alert_body", name, example)
		local actions = nil
		if current then
			actions = {
				{
					text = T("alert_remove"),
					variant = "default",
					onClick = function()
						Save(nil)
					end,
				},
			}
		end
		Theme.Dialog.Show({
			title = T("alert_title"),
			width = 420,
			body = problem and (problem .. "\n" .. body) or body,
			input = { value = initial or "", placeholder = example, maxLetters = 32 },
			actions = actions,
			ok = { text = T("btn_save"), variant = "primary" },
			cancel = T("btn_cancel"),
			onOk = function(dialog)
				local raw = dialog:GetInput() or ""
				local copper, reason = alerts.ParsePrice(raw)
				if reason == "invalid" or reason == "thousands" then
					Agio.Log("info", K.LOG, "alert.price.refused", "Price alert text refused", { reason = reason, itemID = id })
					Open(raw, reason == "thousands" and T("alert_thousands", alerts.FormatInput(15000000)) or T("alert_invalid", example))
					return
				end
				Save(copper)
			end,
		})
	end
	Open(current and alerts.FormatInput(current) or "")
end

F.AskRenameGroup = function(group)
	if not group or group.unresolved == true or not TopListOf(group) then
		return
	end
	AskName(T("title_rename_group"), Model().LabelOf(group), T("btn_save"), function(name)
		local err = NameError(false, group, name)
		if err then
			Toast(err, "warn")
			return false
		end
		local old = Model().LabelOf(group)
		local snap = Snap(T("undo_rename_group", old))
		local ok, why = Model().RenameNode(group, name)
		if not ok then
			Toast(RefuseNameText(why, name), "warn")
			return false
		end
		Commit(snap)
		Toast(T("group_renamed", Model().LabelOf(group)), "success")
		EmitListsChanged()
		F.Render()
		return true
	end)
end

F.AskDeleteList = function()
	local list = ActiveList()
	if not list or IsFavorites(list) then
		return
	end
	local label = Model().LabelOf(list)
	Theme.Dialog.Show({
		title = T("title_delete_list"),
		body = T("confirm_delete", label),
		ok = { text = T("btn_delete"), variant = "danger" },
		cancel = T("btn_cancel"),
		onOk = function()
			if not TopListOf(list) then
				return
			end
			local snap = Snap(T("undo_delete_list", label), list.id)
			local ok, why = Model().DeleteNode(list)
			if not ok then
				Toast(RefuseNameText(why, label), "warn")
				return
			end
			Commit(snap)
			activeNode = Model().FavoriteList()
			collapsed[list] = nil
			Toast(T("list_deleted", label), "info")
			F.PersistLayout()
			EmitListsChanged()
			F.Render()
		end,
	})
end

F.Undo = function()
	if not Transfer().CanUndo() then
		Toast(T("undo_none"), "info")
		return
	end
	local label = Transfer().UndoLabel() or ""
	local ok, why, activeId = Transfer().Undo()
	if not ok then
		Toast(T("import_refused", ReasonText(why)), "warn")
		return
	end
	if activeId then
		local found = nil
		local stored = Model().GetLists()
		for i = 1, #stored do
			if stored[i].id == activeId then
				found = stored[i]
				break
			end
		end
		activeNode = found
	end
	Toast(T("undone", label), "info")
	EmitListsChanged()
	F.Render()
end

function ReasonText(reason, detail)
	return T("reason_" .. tostring(reason), detail or "")
end

local function ResolveName(name)
	local catalog = Agio.ItemCatalog
	if catalog and type(catalog.FindByName) == "function" then
		return catalog.FindByName(name)
	end
	return nil
end

local function ReportPlan(plan)
	if #plan.skipped > 0 then
		Toast(T("import_skipped", Transfer().ShortNames(plan.skipped)), "warn")
	end
	if #plan.flattened > 0 then
		Toast(T("import_flattened", Transfer().ShortNames(plan.flattened)), "warn")
	end
end

--- The names of a list or group as text for a signature (empty when it has none, issue #102).
local function NamesSig(node)
	if type(node.names) ~= "table" then
		return ""
	end
	return "S:" .. tostring(node.names.es or "") .. "|" .. tostring(node.names.en or "")
end

--- The content of a list as the edit dialog saw it: its items, its groups and the label each one shows (in the language
--- shown now, so a change of language makes the open edit stale) with its names.
local function NodeSig(node, includeName)
	local out = {}
	if includeName then
		out[#out + 1] = "N:" .. tostring(Model().LabelOf(node)) .. NamesSig(node)
	end
	for i = 1, #(node.items or {}) do
		local r = node.items[i]
		local alert = r.alertCopper and ("@A:" .. tostring(r.alertCopper)) or ""
		out[#out + 1] = "I:" .. (r.id and tostring(r.id) or ("T:" .. tostring(r.term or ""))) .. alert
	end
	for i = 1, #(node.groups or {}) do
		local g = node.groups[i]
		out[#out + 1] = "G:" .. tostring(Model().LabelOf(g)) .. NamesSig(g) .. "{" .. NodeSig(g, false) .. "}"
	end
	return table.concat(out, ";")
end

local function ListSignature(list)
	if not list then
		return ""
	end
	return NodeSig(list, not IsFavorites(list))
end

local function ListById(id)
	local stored = Model().GetLists()
	for i = 1, #stored do
		if stored[i].id == id then
			return stored[i]
		end
	end
	return nil
end

local function CopyDialogText(dialog)
	local eb = dialog.text
	if eb then
		if eb.SetFocus then eb:SetFocus() end
		if eb.HighlightText then
			eb:HighlightText()
		elseif eb.SetCursorPosition then
			eb:SetCursorPosition(0)
		end
	end
	Toast(T("copied_select"), "info", 2)
end

local function ImportDialogText(dialog)
	local content = dialog:GetText() or ""
	local plan, reason, detail = Transfer().Plan(content, ResolveName)
	if not plan then
		Toast(T("import_refused", ReasonText(reason, detail)), "error")
		return
	end
	if #plan.lists == 0 then
		Toast(T("import_empty"), "warn")
		return
	end
	local before = ActiveList()
	local result = Transfer().Apply(plan, T("undo_import"), { active = before and before.id or nil })
	Toast(T("import_done", result.lists, result.groups, result.items), "success")
	if result.unresolved > 0 then
		Toast(T("unresolved_kept", result.unresolved), "warn")
	end
	ReportPlan(plan)
	if result.created[1] then
		activeNode = result.created[1]
		F.PersistLayout()
	end
	ClearSearch()
	if dialog.Cancel then
		dialog:Cancel()
	end
	EmitListsChanged()
	F.Render()
end

local function ShowEditDialog(listId, text, baseSig, labels)
	Theme.Dialog.Show({
		title = T("menu_edit_text"),
		width = 560,
		body = T("edit_note"),
		text = { value = text or "", height = 284 },
		actions = {
			{ text = T("btn_copy"), variant = "default", close = false, onClick = function(dialog)
				CopyDialogText(dialog)
			end },
			{ text = T("btn_import_new"), variant = "default", close = false, onClick = function(dialog)
				ImportDialogText(dialog)
			end },
		},
		ok = { text = T("btn_save"), variant = "primary" },
		cancel = T("btn_cancel"),
		onOk = function(dialog)
			local content = dialog:GetText() or ""
			local plan, reason, detail = Transfer().Plan(content, ResolveName)
			if not plan then
				Toast(T("import_refused", ReasonText(reason, detail)), "error")
				ShowEditDialog(listId, content, baseSig, labels)
				return
			end
			if #plan.lists == 0 then
				Toast(T("import_empty"), "error")
				ShowEditDialog(listId, content, baseSig, labels)
				return
			end
			local target = ListById(listId)
			if not target then
				Toast(T("reason_list_gone"), "error")
				return
			end
			local ok, why = Transfer().CheckEdit(plan, target, labels)
			if not ok then
				Toast(T("import_refused", ReasonText(why)), "error")
				ShowEditDialog(listId, content, baseSig, labels)
				return
			end
			local summary = Transfer().SummarizeEdit(plan, target)
			Theme.Dialog.Show({
				title = T("menu_edit_text"),
				body = T("edit_confirm", summary.added, summary.removed, summary.unresolved),
				ok = { text = T("btn_save"), variant = "primary" },
				cancel = T("btn_cancel"),
				onOk = function()
					local current = ListById(listId)
					if not current then
						Toast(T("reason_list_gone"), "error")
						return
					end
					if ListSignature(current) ~= baseSig then
						Toast(T("edit_stale"), "warn")
						return
					end
					local result, applyWhy = Transfer().ApplyEdit(Transfer().ConfirmEdit(plan), current, {
						label = T("undo_edit"),
						active = current.id,
						labels = labels,
					})
					if not result then
						Toast(T("import_refused", ReasonText(applyWhy)), "error")
						return
					end
					Toast(T("edit_done", result.groups, result.items), "success")
					if result.unresolved > 0 then
						Toast(T("unresolved_kept", result.unresolved), "warn")
					end
					ReportPlan(plan)
					EmitListsChanged()
					F.Render()
				end,
			})
		end,
	})
end

F.OpenEditText = function()
	local list = ActiveList()
	if not list then
		return
	end
	local exported = Transfer().Export(NameOf, list)
	if not exported then
		Toast(T("reason_list_gone"), "warn")
		return
	end
	local baseSig = ListSignature(list)
	ShowEditDialog(list.id, exported, baseSig, Transfer().ShownLabels(list))
end

local function SwitchList(node)
	if not node then
		return
	end
	CloseGroupField()
	activeNode = node
	ClearSearch()
	F.PersistLayout()
	scrollPx = 0
	if refresh and refresh.IsRunning() then
		refresh.Reprioritise(ActiveKeys())
	elseif refresh and refresh.IsWaiting() then
		F.StartRefresh("picker")
	end
	Agio.Log("info", K.LOG, "picker.active", "Quick buy list active list changed", { list = node.id or "", items = CountOf(node) })
	F.Render()
end

F.OpenListMenu = function()
	local active = ActiveList()
	---@type any[]
	local items = { { header = T("list_dropdown") } }
	local stored = Model().GetLists()
	for i = 1, #stored do
		local list = stored[i]
		local fav = IsFavorites(list)
		items[#items + 1] = {
			label = T("list_count", Model().LabelOf(list), CountOf(list)),
			icon = fav and "favorite" or "list",
			active = list == active,
			onClick = function()
				SwitchList(list)
			end,
		}
	end
	items[#items + 1] = { label = T("menu_new_list"), icon = "plus", onClick = F.NewList }
	if active then
		items[#items + 1] = "-"
		items[#items + 1] = { header = Model().LabelOf(active) }
		if not IsFavorites(active) then
			items[#items + 1] = { label = T("menu_rename_list"), icon = "edit", onClick = F.RenameList }
		end
		items[#items + 1] = { label = T("menu_new_group"), icon = "grid", onClick = F.OpenNewGroup }
		items[#items + 1] = {
			label = T("menu_edit_text"),
			icon = "code",
			key = T("menu_edit_key"),
			onClick = F.OpenEditText,
		}
		if not IsFavorites(active) then
			items[#items + 1] = { label = T("menu_delete_list"), icon = "trash", onClick = F.AskDeleteList }
		end
	end
	if Transfer().CanUndo() then
		items[#items + 1] = "-"
		items[#items + 1] = {
			label = T("menu_undo", Transfer().UndoLabel() or ""),
			icon = "left",
			onClick = F.Undo,
		}
	end
	Theme.Menu.Show(ui.listsBtn, items)
end

-- ---------------------------------------------------------------------------
-- Placement: always docked to the Auction House
-- ---------------------------------------------------------------------------

local function ScreenW()
	local up = _G.UIParent
	local w = up and up.GetWidth and up:GetWidth() or nil
	if type(w) == "number" and w > 0 then
		return w
	end
	return nil
end

local function ScaleRatio(f)
	local up = _G.UIParent
	local uiScale = up and up.GetEffectiveScale and up:GetEffectiveScale() or 1
	if type(uiScale) ~= "number" or uiScale <= 0 then
		uiScale = 1
	end
	local fScale = f and f.GetEffectiveScale and f:GetEffectiveScale() or uiScale
	if type(fScale) ~= "number" or fScale <= 0 then
		fScale = uiScale
	end
	return fScale / uiScale
end

-- Whether the list window fits on `side` of the Auction House now. The room is measured for the open window even while
-- it is the strip: opening it must stay on screen.
local function SideFits(ah, side)
	if not (frame and ah) then
		return true
	end
	local screen = ScreenW()
	if not screen then
		return true
	end
	local fRatio = ScaleRatio(frame)
	local ahRatio = ScaleRatio(ah)
	local width = ((minimized and expandedW) or frame:GetWidth() or K.DEFAULT_W) * fRatio
	local gap = K.DOCK_GAP * fRatio
	if side == "right" then
		local right = ah:GetRight()
		return right ~= nil and right * ahRatio + gap + width <= screen
	end
	local left = ah:GetLeft()
	return left ~= nil and left * ahRatio - gap - width >= 0
end

local function RoomierSide(ah)
	local screen = ScreenW()
	if not (ah and screen and ah.GetLeft and ah.GetRight) then
		return dockPref
	end
	local ahRatio = ScaleRatio(ah)
	local left, right = ah:GetLeft(), ah:GetRight()
	if not (left and right) then
		return dockPref
	end
	local leftSpace = left * ahRatio
	local rightSpace = screen - right * ahRatio
	if math.abs(leftSpace - rightSpace) < 0.5 then
		return dockPref
	end
	return leftSpace > rightSpace and "left" or "right"
end

local function DockSideFor(ah)
	if not frame then
		return "right"
	end
	if SideFits(ah, dockPref) then
		return dockPref
	end
	local other = dockPref == "right" and "left" or "right"
	if SideFits(ah, other) then
		return other
	end
	return RoomierSide(ah)
end

local function HasSavedHouseLayout(ah)
	if not (ah and Agio.Config and Agio.Config.GetLayout) then
		return true
	end
	local key = ah._agioResizeKey
	if type(key) ~= "string" then
		local browse = Agio.AH and Agio.AH.IsBrowse and Agio.AH.IsBrowse()
		key = browse and "ahView" or "ah"
	end
	local saved = Agio.Config.GetLayout(key)
	return type(saved) == "table" and saved.point ~= nil
end

-- When the Auction House has no saved position, centres the AH + buy lists pair as one unit if it fits on screen.
-- Does not persist a layout for the house (it has not been moved by the player).
local function PlaceInitialPair(ah)
	if not (ah and frame) or HasSavedHouseLayout(ah) then
		return
	end
	local screen = ScreenW()
	if not screen or screen <= 0 then
		return
	end
	local ahRatio = ScaleRatio(ah)
	local fRatio = ScaleRatio(frame)
	local ahW = (ah.GetWidth and ah:GetWidth() or 0) * ahRatio
	if ahW <= 0 then
		return
	end
	local listW = ((minimized and Dock.STRIP_W) or (frame.GetWidth and frame:GetWidth()) or expandedW) * fRatio
	local gap = K.DOCK_GAP * fRatio
	local pairW = ahW + gap + listW
	if pairW > screen then
		return
	end
	local pairLeftU = (screen - pairW) / 2
	local ahLeftU = (dockPref == "left") and (pairLeftU + listW + gap) or pairLeftU
	local top = ah.GetTop and ah:GetTop() or nil
	ah:ClearAllPoints()
	if top then
		ah:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", ahLeftU / ahRatio, top)
	else
		local offsetU = ahLeftU + ahW / 2 - screen / 2
		ah:SetPoint("CENTER", _G.UIParent, "CENTER", offsetU / ahRatio, 0)
	end
	if ah.GetLeft and ah.GetRight then
		-- Keep cached test/client coordinates consistent after repositioning.
		Agio.Log("debug", K.LOG, "dock.centre_pair", "Centred Auction House and quick buy list as one pair", {
			side = dockPref, pairW = pairW, screen = screen, ahLeft = ahLeftU,
		})
	end
end

local MakeRoom -- defined below, used when the house is dropped or the side is picked

local function ApplySizeBounds()
	if not frame then
		return
	end
	local ah = AHFrame()
	local ahH = ah and ah.GetHeight and ah:GetHeight() or 0
	local minH = ahH > 0 and ahH or K.MIN_H
	local maxH = ahH > 0 and ahH or K.MAX_H
	local ownWidth = nil
	if minimized or (roller and roller.IsRunning()) then
		ownWidth = frame:GetWidth() or 0
	end
	if frame.SetResizeBounds then
		frame:SetResizeBounds(K.MIN_W, minH, K.MAX_W, maxH)
	elseif frame.SetMinResize then
		frame:SetMinResize(K.MIN_W, minH)
		if frame.SetMaxResize then
			frame:SetMaxResize(K.MAX_W, maxH)
		end
	end
	-- A strip and a roll in progress have widths of their own: only an open window keeps the width bounds. A client that
	-- clamps the frame to a new minimum width while doing so must not widen the strip or stall the roll.
	if ownWidth ~= nil then
		if math.abs((frame:GetWidth() or 0) - ownWidth) >= 0.5 then
			frame:SetWidth(ownWidth)
		end
		return
	end
	local w = frame:GetWidth() or 0
	if w > K.MAX_W then
		frame:SetWidth(K.MAX_W)
	elseif w < K.MIN_W and w > 0 then
		frame:SetWidth(K.MIN_W)
	end
end

local syncingFrameSize = false
-- The window only resizes in width: its height is always the Auction House's height (the resize bounds pin it, and a
-- resize attempt or a changed AH height is corrected here at once).
F.SyncFrameSize = function()
	if syncingFrameSize or not frame then
		return
	end
	-- The strip and a roll have their own width: the open width is kept as it was, and a resize of an open window is kept.
	if minimized or (roller and roller.IsRunning()) then
		return
	end
	local ah = AHFrame()
	local ahH = ah and ah.GetHeight and ah:GetHeight() or 0
	local w = frame:GetWidth() or 0
	local h = frame:GetHeight() or 0
	local targetW = Clamp(w, K.MIN_W, K.MAX_W)
	local targetH = ahH > 0 and ahH or h
	expandedW = targetW
	if math.abs(w - targetW) < 0.5 and math.abs(h - targetH) < 0.5 then
		return
	end
	syncingFrameSize = true
	if math.abs(w - targetW) >= 0.5 then
		frame:SetWidth(targetW)
	end
	if math.abs(h - targetH) >= 0.5 then
		frame:SetHeight(targetH)
	end
	syncingFrameSize = false
end

F.ApplyPlacement = function()
	if not frame then
		return
	end
	counts.placement = counts.placement + 1
	local ah = AHFrame()
	frame:ClearAllPoints()
	if ah then
		placedSide = DockSideFor(ah)
		if placedSide == "left" then
			frame:SetPoint("TOPRIGHT", ah, "TOPLEFT", -K.DOCK_GAP, 0)
		else
			frame:SetPoint("TOPLEFT", ah, "TOPRIGHT", K.DOCK_GAP, 0)
		end
		local h = ah:GetHeight() or 0
		frame:SetHeight(h > 0 and h or K.DEFAULT_H)
	else
		placedSide = dockPref
		frame:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", 0, 0)
		if (frame:GetHeight() or 0) <= 0 then
			frame:SetHeight(K.DEFAULT_H)
		end
	end
	frame:SetClampedToScreen(true)
	ApplySizeBounds()
	UpdateMinimiseButton()
	EnsureDockState("placement")
	if Agio.Tour and type(Agio.Tour.Refresh) == "function" then
		Agio.Tour.Refresh(frame)
	end
end

--- Restores the saved state at once (no roll): the side, the order, the open width or the strip, and the active list.
local function RestoreLayout()
	if not frame then
		return
	end
	local L = (Agio.Config and Agio.Config.GetLayout and Agio.Config.GetLayout(K.LAYOUT_KEY)) or {}
	if type(L) ~= "table" then
		L = {}
	end
	dockPref = L.dockSide == "left" and "left" or "right"
	order = SanitizeOrder(L.order)
	minimized = L.minimized == true
	stripPending = false
	expandedW = Clamp(L.w or K.DEFAULT_W, K.MIN_W, K.MAX_W)
	frame:SetWidth(minimized and Dock.STRIP_W or expandedW)
	ShowChrome(not minimized)
	if type(L.activeList) == "string" then
		local stored = Model().GetLists()
		for i = 1, #stored do
			if stored[i].id == L.activeList then
				activeNode = stored[i]
				break
			end
		end
	end
	ActiveList()
	PlaceInitialPair(AHFrame())
	F.ApplyPlacement()
	Agio.Log("debug", K.LOG, "layout.restore", "Quick buy list placed", { side = placedSide, width = L.w, active = L.activeList, order = order })
end

F.PersistLayout = function()
	if not (frame and Agio.Config and Agio.Config.SaveLayout) then
		return
	end
	ApplySizeBounds()
	local data = { dockSide = dockPref, w = math.floor(expandedW + 0.5), order = order, minimized = minimized }
	local active = ActiveList()
	if active and type(active.id) == "string" then
		data.activeList = active.id
	end
	Agio.Config.SaveLayout(K.LAYOUT_KEY, data)
	-- After a width resize the window is anchored to the Auction House again with the AH's height.
	if AHFrame() then
		F.ApplyPlacement()
	end
end

F.HookAH = function()
	local ah = AHFrame()
	if not ah or hookedAH[ah] or not ah.HookScript then
		return
	end
	hookedAH[ah] = true
	local function Replace()
		if not frame or not frame:IsShown() then
			return
		end
		F.ApplyPlacement()
	end
	-- The house's drag runs on its title bar: the lists follow it through their anchor, and when the drag ends they are
	-- placed again. Both the frame and the title bar are hooked; the signature skips the second report of one drag.
	local lastDragStop = nil
	local function HouseSignature()
		return table.concat({
			tostring(ah.GetLeft and ah:GetLeft()), tostring(ah.GetRight and ah:GetRight()),
			tostring(ah.GetTop and ah:GetTop()), tostring(ah.GetHeight and ah:GetHeight()),
			tostring(frame and frame:GetWidth()), tostring(dockPref), tostring(minimized),
		}, ",")
	end
	local function DragStart()
		lastDragStop = nil
		-- Let the lists follow the house freely during the drag instead of being clamped on top of it.
		if frame and frame.SetClampedToScreen then
			frame:SetClampedToScreen(false)
		end
	end
	local function DragStop()
		if not frame or not frame:IsShown() then
			return
		end
		local sig = HouseSignature()
		if sig == lastDragStop then
			return
		end
		lastDragStop = sig
		local other = dockPref == "right" and "left" or "right"
		if not SideFits(ah, dockPref) and not SideFits(ah, other) then
			if not MakeRoom(dockPref) then
				if frame.SetClampedToScreen then
					frame:SetClampedToScreen(true)
				end
				return
			end
		end
		F.ApplyPlacement()
		lastDragStop = HouseSignature()
	end
	local tb = ah.titlebar or ah.titleBar
	if tb and tb.HookScript then
		tb:HookScript("OnDragStart", DragStart)
		tb:HookScript("OnDragStop", DragStop)
	end
	ah:HookScript("OnDragStart", DragStart)
	ah:HookScript("OnSizeChanged", Replace)
	ah:HookScript("OnShow", Replace)
	ah:HookScript("OnDragStop", DragStop)
	ah:HookScript("OnHide", function()
		if frame and frame:IsShown() then
			QuickBuyList.Hide()
		end
	end)
	Agio.Log("debug", K.LOG, "window.hook_ah", "Quick buy list follows the Auction House", {})
end

--- Minimises the window (rolls it into the strip) or opens it again (rolls it back to its width). The state is kept at
--- once and saved; a press during a roll turns it back from the width it has.
F.SetMinimised = function(on)
	if on and (dragger and dragger.IsPressed()) then
		-- The minimise button lives on the title bar: a press started there must not survive into the strip.
		local grab = dragger.Grab and dragger.Grab() or nil
		local widthFound = frame and frame:GetWidth() or 0
		dragger.Cancel()
		Agio.Log("info", K.LOG, "window.state_repaired", "Quick buy list state repaired", {
			reason = "minimise",
			minimized = true,
			widthFound = widthFound,
			expectedWidth = Dock.STRIP_W,
			stripShown = ui.strip ~= nil and ui.strip:IsShown() == true,
			titleBarShown = ui.bar ~= nil and ui.bar:IsShown() == true,
			bodyShown = ui.box ~= nil and ui.box:IsShown() == true,
			press = true,
			gripShown = grab ~= nil and grab:IsShown() == true,
			stripPending = stripPending,
			rollerRunning = roller and roller.IsRunning() == true or false,
			repairs = "press",
		})
	end
	minimized = on and true or false
	if minimized then
		CloseGroupField()
		Theme.Menu.Hide()
	end
	-- The view is hidden by the roll itself (HideContentForRoll) and drawn when it ends (RollEnded).
	UpdateMinimiseButton()
	roller.Start(minimized and Dock.STRIP_W or expandedW)
	F.PersistLayout()
	Agio.Log("info", K.LOG, "window.minimise", "Quick buy list minimised or opened", { minimized = minimized })
end

--- A roll ended: a minimised window shows its strip; an open one draws its body once at its final width. A strip is not
--- shown while a press holds the title bar (a hidden frame gets no release): it shows when that press is over.
F.RollEnded = function()
	if minimized then
		if ActivePressOnShownGrip() then
			stripPending = true
		else
			stripPending = false
			if dragger and dragger.IsPressed() then
				dragger.Cancel()
			end
			ShowChrome(false)
		end
		F.Render()
	else
		stripPending = false
		ShowChrome(true)
		F.Render()
		F.ScheduleLayout()
	end
	EnsureDockState("roll")
	if frame and Agio.Tour and type(Agio.Tour.Refresh) == "function" then
		Agio.Tour.Refresh(frame)
	end
end

--- Shows the strip that a roll ended under a drag, once the drag is over.
F.SettleStrip = function()
	if stripPending and minimized then
		stripPending = false
		ShowChrome(false)
		F.Render()
	end
end

--- The drop of a drag: the window docks to that side of the Auction House, and the side is remembered.
-- Moves the Auction House sideways, no more than needed, so the lists fit on the side the player dropped them on.
-- Returns true when there is room (or the house moved to make it), false when house + lists are wider than the screen.
---@param side string
---@return boolean
MakeRoom = function(side)
	local ah, screen = AHFrame(), ScreenW()
	local left, right, top = nil, nil, nil
	if ah and screen and ah.GetTop then
		left, right, top = ah:GetLeft(), ah:GetRight(), ah:GetTop()
	end
	if not (ah and left and right and top) then
		return true
	end
	local ahRatio = ScaleRatio(ah)
	local fRatio = ScaleRatio(frame)
	local leftU, rightU, topU = left * ahRatio, right * ahRatio, top * ahRatio
	local ahW = rightU - leftU
	local gapU = K.DOCK_GAP * fRatio
	local need = expandedW * fRatio + gapU
	if ahW + need > screen then
		need = (frame:GetWidth() or expandedW) * fRatio + gapU
	end
	if ahW + need > screen then
		Agio.Kit.Notify(T("dock_no_room"), "info")
		Agio.Log("info", K.LOG, "dock.no_room", "No room for the quick buy list on that side", { side = side, need = need, screen = screen })
		return false
	end
	local targetU = leftU
	if side == "left" and leftU < need then
		targetU = need
	elseif side == "right" and rightU + need > screen then
		targetU = screen - need - ahW
	end
	if math.abs(targetU - leftU) < 0.5 then
		return true
	end
	ah:ClearAllPoints()
	ah:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", targetU / ahRatio, topU / ahRatio)
	if ah._persistLayout then
		ah._persistLayout()
	end
	Agio.Log("info", K.LOG, "dock.make_room", "Auction House moved to make room for the quick buy list", { side = side, by = targetU - leftU })
	return true
end

F.SetDockSide = function(side)
	if side ~= "left" and side ~= "right" then
		return
	end
	if not MakeRoom(side) then
		return
	end
	dockPref = side
	F.ApplyPlacement()
	F.PersistLayout()
	Agio.Log("info", K.LOG, "dock.side", "Quick buy list docked", { side = side })
end

F.OnWindowHidden = function()
	CloseGroupField()
	-- A roll or a drag in progress ends where it is: the next opening restores the saved state at once.
	if roller then
		roller.Cancel()
	end
	if dragger then
		dragger.Cancel()
	end
	stripPending = false
	if refresh then
		refresh.Stop("window_closed")
	end
	refreshAgain = false
	progress = nil
	DropPriceWidths()
	drawnValid = false
	if dragHoverContainer ~= nil then
		SetDragHoverContainer(nil)
	end
	if built then
		Theme.Menu.Hide()
	end
	Agio.Log("info", K.LOG, "window.close", "Quick buy list closed", {})
end

--- The next-frame pass of an opening: the box may only have its size one frame later, so the body is drawn again only when
--- the geometry of the last render is not the current one (or no render has run since the window was shown).
F.LayoutPass = function()
	F.RenderIfGeometryChanged()
end

F.ScheduleLayout = function()
	local after = _G.C_Timer and _G.C_Timer.After
	if not built or type(after) ~= "function" then
		return
	end
	layoutToken = layoutToken + 1
	local token = layoutToken
	after(0, function()
		if token == layoutToken and frame and frame:IsShown() then
			Agio.SafeCall(K.LOG, "layout.next", F.LayoutPass)
		end
	end)
end

-- ---------------------------------------------------------------------------
-- Build
-- ---------------------------------------------------------------------------

local function Build()
	local barH = Theme.TitleBar.Bottom()
	local shell = Theme.Window.Create({
		key = "quicklist",
		name = K.FRAME_NAME,
		title = "",
		header = false,
		contentPad = false,
		nav = false,
		width = K.DEFAULT_W,
		height = K.DEFAULT_H,
		status = true,
		layoutKey = K.LAYOUT_KEY,
		minW = K.MIN_W,
		minH = K.MIN_H,
		maxW = K.MAX_W,
		maxH = K.MAX_H,
		logo = false,
		-- Escape does not close it: only the Auction House does.
		escape = false,
	})
	frame = shell
	frame._persistLayout = F.PersistLayout
	-- Always docked: no free move or undock.
	frame:SetMovable(false)
	-- No close button: the window goes away only with the Auction House window (the shell's button is hidden for good).
	if frame.closeButton then
		frame.closeButton:Hide()
	end
	ui.bar = frame.titleBar
	if ui.bar then
		ui.bar:SetScript("OnDragStart", nil)
		ui.bar:SetScript("OnDragStop", nil)
		ui.bar:RegisterForDrag() -- the window has its own drag: the client must not take the press
	end
	if frame.title then
		frame.title:SetText("")
		frame.title:Hide()
	end
	ui.measure = Text.Create(frame, "dim")
	ui.measure:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
	ui.measure:SetAlpha(0)
	-- The title's right controls end 8 px left of the minimise button (28 px, 9 px from the edge), as in the prototype: the
	-- Listas menu sits where the close button of the other windows is, left of the minimise button.
	ui.leftOfMin = -(K.CLOSE_INSET + K.CLOSE_SIZE + K.CLOSE_GAP)

	ui.logo = _G.CreateFrame("Frame", nil, ui.bar)
	ui.logo:SetSize(K.LOGO_SIZE, K.LOGO_SIZE)
	Theme.Paint(ui.logo, "logo")
	ui.titleStar = ui.bar:CreateTexture(nil, "ARTWORK")
	ui.titleStar:SetSize(K.STAR_SIZE, K.STAR_SIZE)
	ui.titleStar:SetPoint("LEFT", ui.bar, "LEFT", K.LOGO_X, Theme.TitleBar.ContentY())
	Agio.Theme.Icons.Bind(ui.titleStar, "favorite", "acc")
	ui.titleStar:Hide()
	ui.listName = Text.Create(ui.bar, "bar_title")
	ui.listName:SetJustifyH("LEFT")
	ui.listName:SetWordWrap(false)
	ui.listName:SetPoint("LEFT", ui.bar, "LEFT", K.LOGO_X, Theme.TitleBar.ContentY() + K.NAME_DY)
	-- The minimise chevron sits where the close button of the other windows is.
	ui.minBtn = Agio.Kit.CreateIgnoreButton(ui.bar, K.ICON_BTN, T("tip_minimise"), function()
		F.SetMinimised(not minimized)
	end, { iconName = "chevron_right", iconSize = 14, restAlpha = 0.85 })
	ui.minBtn:SetPoint("RIGHT", ui.bar, "RIGHT", -K.CLOSE_INSET, Theme.TitleBar.ContentY())
	ui.listsBtn = Theme.Button.Create(ui.bar, { text = T("list_dropdown"), variant = "small", width = 58, height = K.LIST_H, onClick = function()
		F.OpenListMenu()
	end })
	ui.listsBtn._chev = ui.listsBtn:CreateTexture(nil, "OVERLAY")
	ui.listsBtn._chev:SetSize(K.LIST_CHEV, K.LIST_CHEV)
	ui.listsBtn._chev:SetPoint("RIGHT", ui.listsBtn, "RIGHT", -K.LIST_PAD, 0)
	Agio.Theme.Icons.Bind(ui.listsBtn._chev, "chevron_down", "muted")
	ui.listsBtn:SetPoint("RIGHT", ui.bar, "RIGHT", ui.leftOfMin, Theme.TitleBar.ContentY())

	-- Search row.
	ui.search = Theme.Fields.CreateSearchBox(frame, {
		width = K.DEFAULT_W - 2 * K.MARGIN,
		height = K.SEARCH_H,
		placeholder = T("search_placeholder"),
		tip = T("search_tip"),
	})
	ui.search:SetPoint("TOPLEFT", frame, "TOPLEFT", K.MARGIN, -(barH + K.SEARCH_TOP))
	ui.search:HookScript("OnTextChanged", function(self, userInput)
		if userInput then
			F.SetSearch(self:GetText())
		end
	end)
	Theme.Fields.OnSearchSubmit(ui.search, function(self)
		self:ClearFocus()
		-- Enter adds the first row shown (the window of the suggestions), not the first hit of the search.
		local visible = hits[sugOffset + 1]
		if visible then
			F.AddSuggestion(visible.id)
		end
	end)
	ui.refreshBtn = Agio.Kit.CreateIgnoreButton(frame, K.ICON_BTN, T("tip_refresh"), OnRefreshClick, {
		iconName = "refresh", iconSize = 14, restAlpha = 0.75,
	})
	ui.refreshBtn:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -K.MARGIN, -(barH + K.SEARCH_TOP) - (K.SEARCH_H - K.ICON_BTN) / 2)

	-- Suggestions box.
	ui.sug = Theme.Panels.Create(frame, "inset")
	ui.sugHeader = Text.Create(ui.sug, "dim", K.SIZE_DIM)
	ui.sugHeader:SetPoint("TOPLEFT", ui.sug, "TOPLEFT", 10, -6)
	ui.sugHeader:SetJustifyH("LEFT")
	ui.sugHeader:SetText(T("suggest_header", ""))
	ui.sugCount = Text.Create(ui.sug, "dim", K.SIZE_DIM)
	ui.sugCount:SetPoint("TOPRIGHT", ui.sug, "TOPRIGHT", -10, -6)
	ui.sugCount:SetJustifyH("RIGHT")
	ui.sugCount:SetWordWrap(false)
	ui.sugCount:Hide()
	ui.sugRows = {}
	ui.sug:EnableMouseWheel(true)
	ui.sug:SetScript("OnMouseWheel", OnSugWheel)
	ui.sug:Hide()
	ui.sug._height = 0

	-- Count and order bar.
	ui.orderBar = CreateFrame("Frame", nil, frame)
	ui.orderBar:SetHeight(K.ORDER_BAR_H)
	ui.countLabel = Text.Create(ui.orderBar, "muted", K.SIZE_DIM)
	ui.countLabel:SetPoint("LEFT", ui.orderBar, "LEFT", 0, 0)
	ui.countLabel:SetJustifyH("LEFT")
	ui.countLabel:SetWordWrap(false)
	local orderBtn = CreateFrame("Button", nil, ui.orderBar)
	---@cast orderBtn AgioQuickOrderButton
	ui.orderBtn = orderBtn
	orderBtn:SetHeight(K.ORDER_BAR_H)
	orderBtn:RegisterForClicks("LeftButtonUp")
	orderBtn._label = Text.Create(orderBtn, "dim", K.SIZE_DIM)
	orderBtn._label:SetPoint("LEFT", orderBtn, "LEFT", 0, 0)
	orderBtn._label:SetJustifyH("LEFT")
	orderBtn._label:SetWordWrap(false)
	orderBtn._chev = orderBtn:CreateTexture(nil, "ARTWORK")
	orderBtn._chev:SetSize(K.ORDER_CHEV, K.ORDER_CHEV)
	orderBtn._chev:SetPoint("RIGHT", orderBtn, "RIGHT", 0, 0)
	Agio.Theme.Icons.Bind(orderBtn._chev, "chevron_down", "muted")
	orderBtn:SetScript("OnClick", function()
		F.OpenOrderMenu()
	end)
	orderBtn:SetScript("OnEnter", function()
		Text.Apply(orderBtn._label, "text", K.SIZE_DIM)
		local tip = _G.GameTooltip
		if tip and type(tip.SetOwner) == "function" then
			tip:SetOwner(orderBtn, "ANCHOR_LEFT")
			tip:SetText(Agio.Strings.T("ahorder", "tip_order"))
			tip:Show()
		end
	end)
	orderBtn:SetScript("OnLeave", function()
		Text.Apply(orderBtn._label, "dim", K.SIZE_DIM)
		if _G.GameTooltip and type(_G.GameTooltip.Hide) == "function" then
			_G.GameTooltip:Hide()
		end
	end)

	-- Body box.
	ui.box = _G.CreateFrame("Frame", nil, frame)
	if type(ui.box.SetClipsChildren) == "function" then
		ui.box:SetClipsChildren(true)
	end
	-- The list is one panel, the prototype's .ql-scroll: its rows are the table rows of the list.
	Theme.Paint(ui.box, "panel")
	ui.box:EnableMouseWheel(true)
	ui.box:SetScript("OnMouseWheel", function(_, delta)
		scrollPx = scrollPx - delta * K.WHEEL_PX
		F.Draw()
	end)
	local bar = Agio.Kit.CreateSlimScrollBar(ui.box, {
		width = 5,
		onScroll = function(o)
			local nextOff = math.floor((o or 0) + 0.5)
			if nextOff ~= scrollPx then
				scrollPx = nextOff
				F.Draw()
			end
		end,
	})
	if bar then
		bar:SetPoint("TOPRIGHT", ui.box, "TOPRIGHT", -1, 0)
		bar:SetPoint("BOTTOMRIGHT", ui.box, "BOTTOMRIGHT", -1, 0)
		bar:SetFrameLevel(ui.box:GetFrameLevel() + 5)
	end
	ui.scroll = {}
	function ui.scroll:Update(total, visible, off)
		if not bar then
			return false
		end
		bar:SetRange(total or 0, visible or 0)
		bar:SetOffset(off or 0, true)
		return (total or 0) > (visible or 0)
	end
	ui.box:HookScript("OnSizeChanged", function()
		if built then
			Theme.Window.Resized(ui.box, "quickbuy.box", F.RenderIfGeometryChanged)
		end
	end)
	-- The empty state: the prototype's .empty, an icon over the caption, centred in the free area of the body.
	ui.empty = CreateFrame("Frame", nil, ui.box)
	ui.empty:SetPoint("TOPLEFT", ui.box, "TOPLEFT", 0, 0)
	ui.empty:SetPoint("BOTTOMRIGHT", ui.box, "BOTTOMRIGHT", 0, 0)
	ui.emptyBody = CreateFrame("Frame", nil, ui.empty)
	ui.emptyBody:SetPoint("CENTER", ui.empty, "CENTER", 0, 0)
	ui.emptyIcon = ui.emptyBody:CreateTexture(nil, "ARTWORK")
	ui.emptyIcon:SetSize(K.EMPTY_ICON, K.EMPTY_ICON)
	ui.emptyIcon:SetPoint("TOP", ui.emptyBody, "TOP", 0, 0)
	ui.emptyText = Text.Create(ui.emptyBody, "body", "muted")
	ui.emptyText:SetPoint("TOP", ui.emptyIcon, "BOTTOM", 0, -K.EMPTY_GAP)
	ui.emptyText:SetJustifyH("CENTER")
	ui.emptyText:SetWordWrap(true)
	ui.empty:Hide()

	ui.status = frame.statusText
	ui.status:SetText(T("status_last_scan"))

	-- The minimised strip: the window's whole area while it is minimised. It shows the chevron pointing away from the Auction
	-- House at its top (UpdateMinimiseButton) and the active list's item count at its bottom, and no word; a click opens it.
	ui.strip = _G.CreateFrame("Button", nil, frame) --[[@as AgioQuickStrip]]
	ui.strip:SetAllPoints(frame)
	ui.strip:SetFrameLevel((frame:GetFrameLevel() or 0) + 10)
	ui.stripChev = ui.strip:CreateTexture(nil, "ARTWORK")
	ui.stripChev:SetSize(K.LIST_CHEV, K.LIST_CHEV)
	ui.stripChev:SetPoint("TOP", ui.strip, "TOP", 0, -K.STRIP_PAD)
	ui.stripCount = Text.Create(ui.strip, "muted", K.SIZE_DIM)
	ui.stripCount:SetPoint("BOTTOM", ui.strip, "BOTTOM", 0, K.STRIP_PAD)
	ui.stripCount:SetJustifyH("CENTER")
	ui.stripCount:SetWordWrap(false)
	ui.strip:SetScript("OnEnter", function(self)
		Theme.Tooltip.Show(self, self._tooltip or "", "ANCHOR_LEFT")
	end)
	ui.strip:SetScript("OnLeave", function()
		Theme.Tooltip.Hide()
	end)
	ui.strip:Hide()

	-- The roll of the width and the drag to the other side. Both act on the title bar (the body's grip) and on the strip.
	roller = Dock.NewRoller(frame, function()
		F.RollEnded()
	end, HideContentForRoll)
	dragger = Dock.NewDrag({
		frame = frame,
		house = AHFrame,
		gap = K.DOCK_GAP,
		onDock = function(side)
			F.SetDockSide(side)
		end,
		onEnd = function()
			F.SettleStrip()
			EnsureDockState("drag")
		end,
	})
	dragger.Attach(ui.bar)
	dragger.Attach(ui.strip, function()
		F.SetMinimised(false)
	end)

	frame:HookScript("OnShow", function()
		F.HookAH()
		F.ScheduleLayout()
	end)
	frame:HookScript("OnSizeChanged", function()
		if built then
			F.SyncFrameSize()
			Theme.Window.Resized(frame, "quickbuy.frame", F.RenderIfGeometryChanged)
		end
	end)
	frame:HookScript("OnHide", function()
		F.OnWindowHidden()
	end)

	-- Docked to the Auction House: a click or a drag that raises one of the two raises the other.
	local house = AHFrame()
	if house then
		Theme.Window.KeepTogether(house, frame)
	end

	refresh = ReplaceRefresh()
	Agio.Theme.Windows.Register("quick_buy_list", {
		frame = frame,
		close = function() QuickBuyList.Hide() end,
		relayout = function()
			if built then
				F.Render()
			end
		end,
	})
	-- Every change of the text size, the variation, the accent or the language runs the text layouts first (Text.Refresh,
	-- Text.RefreshLanguage), so the price widths are dropped there, before the rows are drawn again with the new ones. The
	-- Theme listener below draws after that, and its draw reads the widths the first one measured.
	Text.OnFontsChanged(function()
		DropPriceWidths()
		suggestionFontVersion = suggestionFontVersion + 1
		if built then
			F.Render()
		end
	end)
	Theme.OnChange(function()
		if built then
			UpdateMinimiseButton()
			F.Render()
		end
	end)

	built = true
	MeasureColumns(0)
	F.LayoutTitleBar()
	F.LayoutMain()
	F.UpdateOrderBar()
	F.UpdateStatus()
	frame:Hide()
	F.HookAH()

	-- A price read anywhere (a browse, the Buy and Sell tabs, the Sniper): the active list shows it on the next frame.
	Agio.PriceFeed.Subscribe("ah.lists", {
		frame = frame,
		onChange = function(keys)
			if drawing then
				return
			end
			if keys == nil then
				F.Render()
				return
			end
			local shown = ActiveKeys()
			for i = 1, #keys do
				if shown[keys[i]] then
					F.Render()
					return
				end
			end
		end,
	})

	if not eventsRegistered then
		eventsRegistered = true
		if Agio.Events and Agio.Events.RegisterWoWEvent then
			local function OnBrowse()
				if not built or Agio.AH.Query.IsPageScanAnswer() then
					return
				end
				local items = Agio.AH.Query.GetBrowseItems()
				local now = _G.GetTime and _G.GetTime() or nil
				if Agio.MODULES.PriceRefresh and Agio.MODULES.PriceRefresh.Dispatch then
					Agio.MODULES.PriceRefresh.Dispatch(items, now)
				elseif refresh then
					refresh.Answer(items)
				end
			end
			Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", OnBrowse)
			Agio.Events.RegisterWoWEvent("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", OnBrowse)
		end
		if Agio.Events and Agio.Events.On then
			Agio.Events.On("AH_CLOSED", function() QuickBuyList.Hide() end)
			Agio.Events.On("AH_HOUSE_CHANGED", function()
				if frame and frame:IsShown() then
					F.Render()
				end
			end)
			Agio.Events.On("ITEM_INFO_LOADED", OnItemInfoLoaded)
			-- A language change: the rows keep the names of the language they were built in, so they are built again.
			Agio.Events.On("LANGUAGE_CHANGED", function()
				if frame and frame:IsShown() then
					DrawSuggestions(ActiveList())
					F.Render()
				end
			end)
			-- The browse index is ready, or its names arrived: a search that is open is searched again (the offset is kept).
			Agio.Events.On("BROWSE_INDEX_CHANGED", RefreshSuggestionsIfShown)
			Agio.Events.On("AH_THROTTLE_READY", function()
				if refresh then
					refresh.Pump()
				end
			end)
			Agio.Events.On("AH_BUY_SELECTION_CHANGED", function(id)
				currentId = tonumber(id)
				if frame and frame:IsShown() then
					F.Draw()
				end
			end)
			Agio.Events.On("AH_LISTS_CHANGED", function()
				if frame and frame:IsShown() and not drawing then
					F.Render()
				end
			end)
		end
	end
	Agio.Log("debug", K.LOG, "window.built", "Quick buy list window built", {})
	return frame
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

--- The fixed grid/layout data of the window for the offline tests.
---@return table|nil
function QuickBuyList.Grid()
	if not built then
		return nil
	end
	local out = {
		priceX = offs.price, pctX = offs.pct, priceW = cols.priceW, pctW = cols.pctW,
		rowInset = K.BAR_INSET,
		order = order,
		cells = {},
	}
	for i = 1, #drawnRows do
		local d = drawnRows[i]
		local e = d.entry
		if e.kind == "item" then
			out.cells[#out.cells + 1] = {
				row = d.row, price = d.row._price, pct = d.row._pct,
				id = e.id, container = e.container, shown = e.shown, ratio = e.ratio,
			}
		end
	end
	return out
end

function QuickBuyList.ApplyBrowseMode()
	if built then
		-- The Auction House window may have changed its size or its place with the mode (its own layout in browse mode): the
		-- list docks to it again, on the side that fits.
		if frame and frame:IsShown() then
			F.ApplyPlacement()
		end
		F.LayoutMain()
	end
end

local openingAH = false

function QuickBuyList.Show()
	if not _G.CreateFrame then
		return
	end
	-- The Auction House window opens beside the list in browse mode, with or without Agio Sync.
	local ah = _G["AgioAHFrame"]
	if not openingAH and not (ah and ah.IsShown and ah:IsShown()) then
		local AH = Agio.AH
		local AHFrame = Agio.UI and Agio.UI.AHFrame
		if not (AH and AH.IsBrowse and AH.IsBrowse()) and AHFrame and type(AHFrame.OpenBrowse) == "function" then
			openingAH = true
			local ok, err = pcall(AHFrame.OpenBrowse)
			openingAH = false
			if not ok then
				Agio.Log("error", K.LOG, "ah.open.failed", "Opening AH browse window failed", { error = tostring(err) })
			end
		end
	end
	if not built then
		Build()
	end
	if not frame or frame:IsShown() then
		return
	end
	F.HookAH()
	RestoreLayout()
	frame:Show()
	Agio.Log("info", K.LOG, "window.open", "Quick buy list opened", { side = placedSide })
	F.Render()
	F.ScheduleLayout()
	F.StartRefresh("open")
end

---@return number|nil
function QuickBuyList.CurrentItemIdForTests()
	return currentId
end

--- Offline tests: the inline name field of "Nuevo grupo" (nil before the window is built).
---@return table|nil
function QuickBuyList.NewGroupFieldForTests()
	return groupField
end

--- Makes the list with the given stable id the active list (generic auction API). Returns true when it exists.
---@param listId string|nil
---@return boolean selected
function QuickBuyList.SetActiveList(listId)
	local list = type(listId) == "string" and ListById(listId) or nil
	if not list then
		return false
	end
	CloseGroupField()
	activeNode = list
	collapsed[list] = nil
	ClearSearch()
	F.PersistLayout()
	F.Render()
	return true
end

--- The id of the active list (stable id), for tests and the Buy view undo snapshot.
---@return string|nil
function QuickBuyList.ActiveListId()
	local active = ActiveList()
	return active and active.id or nil
end

function QuickBuyList.Prewarm()
	if not built then
		Build()
	end
	if frame and frame:IsShown() then
		frame:Hide()
	end
end

function QuickBuyList.Hide()
	if not (frame and frame:IsShown()) then
		return
	end
	frame:Hide()
end

function QuickBuyList.CloseWithWindow()
	QuickBuyList.Hide()
end

---@return boolean
function QuickBuyList.IsShown()
	return frame ~= nil and frame:IsShown()
end

--- True while the window is rolled into its strip (the saved state, also when the window is hidden).
---@return boolean
function QuickBuyList.IsMinimised()
	return minimized
end

--- The lit zone of the Auction House tour's lists step: the minimise button, or the strip when the window is minimised.
--- Nil while the window is not built or not shown. Works in browse mode too.
---@return Frame|nil
function QuickBuyList.TourListsZone()
	if not built or not frame or not frame:IsShown() then
		return nil
	end
	if minimized then
		return ui.strip
	end
	return ui.minBtn
end

--- Opens the "Editar como texto" dialog of the active list (the Listas menu does the same).
function QuickBuyList.OpenEditText()
	if not built then
		Build()
	end
	if frame and not frame:IsShown() then
		QuickBuyList.Show()
	end
	F.OpenEditText()
end

--- Offline tests: forgets that a browse index prewarm is waiting for a search (its callback may never run in a test).
function QuickBuyList.ResetSuggestionsForTests()
	sugPrewarm = false
end

--- Offline tests: the widgets of the window as drawn now. Builds the window when it is not built yet.
---@return table|nil
function QuickBuyList.WindowForTests()
	if not _G.CreateFrame then
		return nil
	end
	if not built then
		Build()
	end
	F.Render()
	local rows = {}
	for i = 1, #drawnRows do
		rows[#rows + 1] = drawnRows[i].row
	end
	return {
		frame = frame,
		titleBar = ui.bar,
		closeButton = frame.closeButton,
		listName = ui.listName,
		titleStar = ui.titleStar,
		minimiseBtn = ui.minBtn,
		strip = ui.strip,
		stripChev = ui.stripChev,
		stripCount = ui.stripCount,
		minimised = minimized,
		rolling = roller ~= nil and roller.IsRunning(),
		expandedW = expandedW,
		dragger = dragger,
		listsBtn = ui.listsBtn,
		search = ui.search,
		refresh = ui.refreshBtn,
		suggestions = ui.sug,
		suggestionHeader = ui.sugHeader,
		suggestionCount = ui.sugCount,
		suggestionRows = ui.sugRows,
		suggestionOffset = sugOffset,
		suggestionTotal = sugTotal,
		orderBar = ui.orderBar,
		countLabel = ui.countLabel,
		orderBtn = ui.orderBtn,
		status = ui.status,
		box = ui.box,
		empty = ui.empty,
		emptyText = ui.emptyText,
		sections = drawnSections,
		rows = rows,
		entries = entries,
		activeList = ActiveList(),
		lists = Model().GetLists(),
		dockSide = placedSide,
		dockPref = dockPref,
		counts = counts,
		main = ui.box,
	}
end

-- Guided tour (UI/Tours/Lists.lua, shared by the Auction House Buy tours): the zones of the window as drawn now, read only.
-- Nil while the window is not built or not shown, and while it is rolled into its strip (only the strip step runs then). It
-- creates nothing.
do
	local function TourFirstGroup()
		for i = 1, #entries do
			if entries[i].kind == "section" and entries[i].secKind == "group" then
				return entries[i]
			end
		end
		return nil
	end

	---@return table|nil
	function QuickBuyList.TourParts()
		if not built or not frame or not frame:IsShown() or minimized then
			return nil
		end
		local parts = {
			titleBar = ui.bar, listName = ui.listName, listsBtn = ui.listsBtn, search = ui.search, suggestions = ui.sug,
			refresh = ui.refreshBtn, status = ui.status, orderBar = ui.orderBar, empty = ui.empty,
			hasGroups = TourFirstGroup() ~= nil,
		}
		for i = 1, #drawnRows do
			if drawnRows[i].entry.kind == "item" then
				parts.row = drawnRows[i].row
				break
			end
		end
		for i = 1, #drawnSections do
			if drawnSections[i]._kind == "group" then
				parts.group = drawnSections[i]
				break
			end
		end
		return parts
	end

	--- Scrolls the body so the first group of the active list is at its top, with the window's own scroll (a wheel turn
	--- does the same). Nothing else changes.
	function QuickBuyList.TourReveal()
		if not built or minimized then
			return
		end
		local group = TourFirstGroup()
		if group then
			scrollPx = group.y
			F.Draw()
		end
	end
end

return QuickBuyList
