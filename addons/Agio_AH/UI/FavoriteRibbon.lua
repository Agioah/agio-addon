-- The favorite ribbon of an item row (#250): the one Comprar draws, shared by Comprar's list, Vender's bag list and the
-- Favoritos list. A favorite shows it filled; any other item shows it empty while the pointer is over its row (the prototype's
-- .ah-fv). Clicking it toggles the item in the Favorites list. One change is one undo entry in BuyListsTransfer ("Deshacer"),
-- which puts the item back in its group and at its position. The ribbon is a child Button, so its press never starts the row's
-- drag. Nothing here sends a request to the house.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.UI = Agio.UI or {}

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ah", {
		favorite_added = { es = "%s añadido a Favoritos.", en = "%s added to Favorites." },
		favorite_removed = { es = "%s quitado de Favoritos.", en = "%s removed from Favorites." },
		favorite_undo_add = { es = "Agregar %s", en = "Add %s" },
		favorite_undo_remove = { es = "Quitar %s", en = "Remove %s" },
	})
end

---@class AHFavoriteRibbon
local FavoriteRibbon = {}
Agio.UI.FavoriteRibbon = FavoriteRibbon

local RIBBON = 16 -- the prototype's .ah-fv svg

--- The item id of a list entry or an item record (nil when it has none).
---@param item table|nil
---@return number|nil
function FavoriteRibbon.ItemID(item)
	if type(item) ~= "table" then
		return nil
	end
	local id = tonumber(item.id) or tonumber(item.itemID)
	if not id and type(item.itemKey) == "table" then
		id = tonumber(item.itemKey.itemID)
	end
	return id
end

--- True when the item is in the Favorites list (the active Agio store only, so it agrees with the Favoritos list).
---@param item table|nil
---@return boolean
function FavoriteRibbon.IsFavorite(item)
	local id = FavoriteRibbon.ItemID(item)
	local Lists = Agio.MODULES and Agio.MODULES.ShoppingLists
	return (id and Lists and type(Lists.IsFavorite) == "function" and Lists.IsFavorite(id)) or false
end

--- Adds the item to Favorites or takes it out, with its undo entry and a toast. Returns true when the store changed.
--- A refused change leaves no undo entry and no toast.
---@param item table an item record or a list entry (its id or itemKey, and its name)
---@return boolean changed
function FavoriteRibbon.Toggle(item)
	local id = FavoriteRibbon.ItemID(item)
	if not id then
		return false
	end
	local nextFavorite = not FavoriteRibbon.IsFavorite(item)
	local name = tostring(item.name or ("#" .. tostring(id)))
	local Transfer = Agio.MODULES and Agio.MODULES.BuyListsTransfer
	local Lists = Agio.MODULES and Agio.MODULES.ShoppingLists
	-- The undo snapshot is kept only when the star really changed: a refused toggle leaves no "Deshacer" entry.
	local snapshot = nil
	if Transfer and type(Transfer.Capture) == "function" then
		local Quick = Agio.UI and Agio.UI.QuickBuyList
		local activeId = Quick and type(Quick.ActiveListId) == "function" and Quick.ActiveListId() or nil
		local labelKey = nextFavorite and "favorite_undo_add" or "favorite_undo_remove"
		local label = (Agio.Strings and Agio.Strings.T and Agio.Strings.T("ah", labelKey, name)) or name
		snapshot = Transfer.Capture(label, activeId)
	end
	local stored = false
	if Lists and type(Lists.SetFavorite) == "function" then
		stored = Lists.SetFavorite(id, nextFavorite) == nextFavorite
	end
	if not stored then
		return false
	end
	if snapshot then
		Transfer.Commit(snapshot)
	end
	if Agio.Kit and type(Agio.Kit.Notify) == "function" then
		local key = nextFavorite and "favorite_added" or "favorite_removed"
		Agio.Kit.Notify(Agio.Strings.T("ah", key, name), nextFavorite and "success" or "info")
	end
	if Agio.Events and type(Agio.Events.Emit) == "function" then
		Agio.Events.Emit("AH_LISTS_CHANGED")
	end
	return true
end

--- Creates the ribbon of a row: `row._favBtn` (the clickable button, a child of the row), `row._favBase` (the dark edge under
--- it) and `row._favTex` (the ribbon). The caller places `row._favBtn`, sets its click and calls Update.
---@param row table the row frame
---@return table btn the ribbon button
function FavoriteRibbon.Create(row)
	local btn = _G.CreateFrame("Button", nil, row)
	btn:SetSize(RIBBON, RIBBON)
	btn:RegisterForClicks("LeftButtonUp")
	-- The dark ribbon under the mark: the edge of a favorite's ribbon, the fill of the empty one (OfferGrid.PaintFavoriteMark).
	row._favBase = btn:CreateTexture(nil, "BORDER")
	row._favBase:SetPoint("CENTER")
	row._favTex = btn:CreateTexture(nil, "ARTWORK")
	row._favTex:SetSize(RIBBON, RIBBON)
	row._favTex:SetPoint("CENTER")
	row._favBtn = btn
	return btn
end

--- Shows the ribbon when the row allows it and the item is a favorite, or the pointer is over the row. A row that does not
--- allow it (the ignored view, a list without favorites) never shows it.
---@param row table a row made by Create
function FavoriteRibbon.Show(row)
	if not row._favBtn then
		return
	end
	local over = row.IsMouseOver and row:IsMouseOver() or false
	row._favBtn:SetShown((row._favAllowed and (row._favOn or over)) and true or false)
end

--- Paints the ribbon for the item's state and shows it under the rule (Show). `allowed` false hides it for good.
---@param row table a row made by Create
---@param isFav boolean
---@param allowed boolean
function FavoriteRibbon.Update(row, isFav, allowed)
	if not row._favBtn then
		return
	end
	row._favAllowed = allowed == true
	row._favOn = row._favAllowed and isFav == true or false
	Agio.UI.OfferGrid.PaintFavoriteMark(row, row._favOn)
	FavoriteRibbon.Show(row)
end

--- Makes the ribbon follow the pointer over the row and over the given frames (the row's hover shows it, as in Comprar).
---@param row table a row made by Create
---@param frames Frame[]|nil the frames of the row that also count as its hover
function FavoriteRibbon.HookHover(row, frames)
	local function Refresh()
		FavoriteRibbon.Show(row)
	end
	row:HookScript("OnEnter", Refresh)
	row:HookScript("OnLeave", Refresh)
	if row._favBtn then
		row._favBtn:HookScript("OnLeave", Refresh)
	end
	for _, f in ipairs(frames or {}) do
		f:HookScript("OnEnter", Refresh)
		f:HookScript("OnLeave", Refresh)
	end
end

return FavoriteRibbon
