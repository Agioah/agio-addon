local Agio = _G.Agio or {}
_G.Agio = Agio

-- ShoppingLists: the fixed account favorites list of the Auction House (★ Favoritos / Favorites, owner decision D17)
-- and the small helpers shared with the buy lists. The Favorites list is a normal stored list of BuyLists, always
-- first, with the fixed id "favorites" and its label from i18n. There is no saved name and no account/character scope:
-- the star of the Buy tab adds an item to this list or removes it from its root and groups.

local Lists = {}
Agio.MODULES.ShoppingLists = Lists

Lists.FAVORITES_ID = "favorites"

if Agio.Strings and Agio.Strings.Register then
	Agio.Strings.Register("ahlists", {
		favorites = { es = "Favoritos", en = "Favorites" },
	})
end

local function Trim(str)
	return (tostring(str or ""):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function Fold(str)
	return Trim(str):lower()
end

--- A deep copy of plain data (tables, strings, numbers, booleans). Used for snapshots: a copy never shares a table with the
--- store it was taken from.
---@param value any
---@return any
function Lists.CopyTree(value)
	if type(value) ~= "table" then
		return value
	end
	local out = {}
	for k, v in pairs(value) do
		out[k] = Lists.CopyTree(v)
	end
	return out
end

--- True for the fixed Favorites list (by its fixed id).
---@param node any
---@return boolean
function Lists.IsFavorites(node)
	return type(node) == "table" and node.id == Lists.FAVORITES_ID
end

--- True for the fixed Favorites name in either UI language ("Favoritos" / "Favorites", with an optional leading star):
--- a list or group may not take it as its own name. BuyLists and BuyListsTransfer share this check.
---@param name any
---@return boolean
function Lists.IsFavoritesName(name)
	local f = Fold(name)
	if f:sub(1, #"★ ") == "★ " then
		f = Trim(f:sub(#"★ " + 1))
	end
	return f == "favoritos" or f == "favorites"
end

--- The label of the fixed Favorites list in the client language.
---@return string
function Lists.FavoritesLabel()
	if Agio.Strings and Agio.Strings.T then
		return Agio.Strings.T("ahlists", "favorites")
	end
	return "Favorites"
end

--- The label of a list or group: Favorites shows its i18n label; the unresolved group and the other lists are BuyLists'.
---@param node table
---@return string
function Lists.LabelOf(node)
	if Lists.IsFavorites(node) then
		return Lists.FavoritesLabel()
	end
	local Model = Agio.MODULES.BuyLists
	if Model and type(Model.LabelOf) == "function" then
		return Model.LabelOf(node)
	end
	return tostring(node and node.name or "")
end

--- The fixed Favorites list of the store (a normal BuyLists list). Nil only without a store.
---@return table|nil
function Lists.FavoriteList()
	local Model = Agio.MODULES.BuyLists
	if Model and type(Model.FavoriteList) == "function" then
		return Model.FavoriteList()
	end
	return nil
end

--- True when the item id sits anywhere in the Favorites list (its root or a group).
---@param itemId number
---@return boolean
function Lists.IsFavorite(itemId)
	local id = tonumber(itemId)
	if not id then
		return false
	end
	-- A check reads only: the store is not created by it (the first real change creates it).
	local Model = Agio.MODULES.BuyLists
	if not Model or type(Model.FavoriteListForRead) ~= "function" then
		return false
	end
	local fav = Model.FavoriteListForRead()
	local function Holds(container)
		if type(container) ~= "table" or type(container.items) ~= "table" then
			return false
		end
		for i = 1, #container.items do
			if container.items[i].id == id then
				return true
			end
		end
		return false
	end
	if Holds(fav) then
		return true
	end
	for i = 1, #(fav.groups or {}) do
		if Holds(fav.groups[i]) then
			return true
		end
	end
	return false
end

--- Sets or clears a favorite in the fixed Favorites list. Adding puts the item in its root when it is not in the list
--- yet; removing takes it out of the root and every group of Favorites. Returns the resulting state.
---@param itemId number|string
---@param enabled boolean
---@return boolean
function Lists.SetFavorite(itemId, enabled)
	local id = tonumber(itemId)
	if not id or id <= 0 then
		return false
	end
	local Model = Agio.MODULES.BuyLists
	local fav = Lists.FavoriteList()
	if not fav or not Model then
		return false
	end
	local adding = enabled == true
	if adding then
		if not Lists.IsFavorite(id) then
			local ok, reason = Model.AddItem(fav, id)
			if not ok then
				Agio.Log("warn", "ah.lists", "favorite.refused", "Favorite not saved", { itemId = id, reason = reason })
			end
		end
	else
		if type(Model.RemoveItemEverywhere) == "function" then
			Model.RemoveItemEverywhere(fav, id)
		else
			local function Remove(container)
				if type(container) ~= "table" or type(container.items) ~= "table" then
					return
				end
				for i = #container.items, 1, -1 do
					if container.items[i].id == id then
						table.remove(container.items, i)
					end
				end
			end
			Remove(fav)
			for i = 1, #(fav.groups or {}) do
				Remove(fav.groups[i])
			end
		end
	end
	return Lists.IsFavorite(id)
end

--- Scope of a search. A text search runs across all categories, so the category filters only apply to an empty query.
---@param query string
---@param catFilters any
---@param catImplicit any
---@return any filters
---@return any implicit
function Lists.SearchScope(query, catFilters, catImplicit)
	if tostring(query or ""):gsub("%s", "") ~= "" then
		return nil, nil
	end
	return catFilters, catImplicit
end

return Lists
