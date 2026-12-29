-- Item and recipe names for the Professions Hub: one resolver for every list, row and tooltip, so a name
-- still shows when the client has not cached the item yet. Order for an item:
--   1. Agio.Client.GetItemInfo (the client's cached item data)
--   2. the recipe's name from C_TradeSkillUI, for a product (when the caller passes its recipe)
--   3. the core item catalog (Agio.ItemCatalog.Get(id).name, the name in the client language; an id not stored yet is
--      requested from the client at once, and its name is stored when the client answers)
--   4. Agio.ItemKey.GetName (History365 metadata; it also asks the client to load the item)
--   5. a short placeholder, "?", only when nothing knows the item
-- Names are cached once resolved (they do not change). A placeholder is never cached, so a later
-- GET_ITEM_INFO_RECEIVED resolves the row on the next render.
local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local HubNames = {}
Agio.MODULES.HubNames = HubNames

HubNames.PLACEHOLDER = "?"

local resolved = {} -- itemID -> name (only real names)
local requested = {} -- itemID -> true once the client was asked to load the item
local PLACEHOLDER_PATTERNS = {
	"^Item #%d+$",
	"^Objeto #%d+$",
	"^Receta #%d+$",
	"^Recipe #%d+$",
	"^Objeto$",
	"^Object$",
	"^%?$",
	"^%.%.%.$",
	"^\226\128\166$",
}

---@param text any
---@return boolean true when the text is a placeholder and not a real name
function HubNames.IsPlaceholder(text)
	local s = tostring(text or "")
	if s == "" then
		return true
	end
	for i = 1, #PLACEHOLDER_PATTERNS do
		if s:match(PLACEHOLDER_PATTERNS[i]) then
			return true
		end
	end
	return false
end

-- The client-language name the item catalog stores for the id. An id the catalog does not store yet is queued for the
-- fill by Get, and the caller falls through to the next step.
---@param id number
---@return string|nil
local function CatalogNameOf(id)
	local catalog = Agio.ItemCatalog
	if not catalog or type(catalog.Get) ~= "function" then
		return nil
	end
	local rec = catalog.Get(id)
	if rec and type(rec.name) == "string" and rec.name ~= "" then
		return rec.name
	end
	return nil
end

---@param id number
---@return string|nil
local function ClientItemName(id)
	if Agio.Client.Has("GetItemInfo") then
		local ok, name = Agio.SafeCall("prof.names", "citem.info", Agio.Client.GetItemInfo, id)
		if ok and type(name) == "string" and name ~= "" then
			return name
		end
	end
	return nil
end

-- Asks the client to load the item data once; the answer arrives as GET_ITEM_INFO_RECEIVED.
---@param id number
local function RequestItem(id)
	if requested[id] then
		return
	end
	requested[id] = true
	Agio.SafeCall("prof.names", "citem.request", Agio.Client.RequestLoadItemDataByID, id)
end

---@param spellID number
---@return string|nil
local function RecipeNameOf(spellID)
	local api = _G.C_TradeSkillUI
	if api and type(api.GetRecipeInfo) == "function" then
		local ok, info = Agio.SafeCall("prof.names", "recipe.info", api.GetRecipeInfo, spellID)
		if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
			return info.name
		end
	end
	return nil
end

--- Name of an item, or nil while nothing knows it (the caller decides how to show that).
---@param itemID any
---@param opts table|nil { recipeSpellID = number, for a product: the recipe that makes it }
---@return string|nil
function HubNames.Resolved(itemID, opts)
	local id = tonumber(itemID)
	if not id or id <= 0 then
		return nil
	end
	if resolved[id] then
		return resolved[id]
	end
	local name = ClientItemName(id)
	if not name and opts then
		local spellID = tonumber(opts.recipeSpellID)
		if spellID then
			name = RecipeNameOf(spellID)
		end
	end
	if not name then
		name = CatalogNameOf(id)
	end
	if not name and Agio.ItemKey and type(Agio.ItemKey.GetName) == "function" then
		local ok, text = Agio.SafeCall("prof.names", "itemkey.name", Agio.ItemKey.GetName, "i:" .. tostring(id))
		if ok and type(text) == "string" and not HubNames.IsPlaceholder(text) then
			name = text
		end
	end
	if name then
		resolved[id] = name
		return name
	end
	-- Agio.ItemKey.GetName already asked the client once; ask here only when it is not available.
	if not (Agio.ItemKey and type(Agio.ItemKey.GetName) == "function") then
		RequestItem(id)
	end
	return nil
end

--- Name of an item for display: always a string (the placeholder while the item is unknown).
---@param itemID any
---@param opts table|nil
---@return string
function HubNames.Name(itemID, opts)
	return HubNames.Resolved(itemID, opts) or HubNames.PLACEHOLDER
end

--- Name of a recipe for display: the hint given by the caller, then the client's spell name.
---@param spellID any
---@param hint string|nil
---@return string
function HubNames.RecipeName(spellID, hint)
	if type(hint) == "string" and hint ~= "" and not HubNames.IsPlaceholder(hint) then
		return hint
	end
	local id = tonumber(spellID)
	if id and id > 0 then
		local C = _G.C_Spell
		if C and type(C.GetSpellInfo) == "function" then
			local ok, info = Agio.SafeCall("prof.names", "spell.info", C.GetSpellInfo, id)
			if ok and type(info) == "table" and type(info.name) == "string" and info.name ~= "" then
				return info.name
			end
		end
		local named = RecipeNameOf(id)
		if named then
			return named
		end
	end
	return HubNames.PLACEHOLDER
end

--- Icon of an item (the client's icon, from the item's instant data), or nil.
---@param itemID any
---@return number|nil
function HubNames.Icon(itemID)
	local id = tonumber(itemID)
	if not id or id <= 0 then
		return nil
	end
	if Agio.Client.Has("GetItemInfoInstant") then
		local ok, icon = Agio.SafeCall("prof.names", "icon.instant", function()
			return select(5, Agio.Client.GetItemInfoInstant(id))
		end)
		if ok and icon then
			return icon
		end
	end
	return nil
end

--- Forgets the session caches (tests).
function HubNames.ResetForTests()
	resolved = {}
	requested = {}
end

return HubNames
