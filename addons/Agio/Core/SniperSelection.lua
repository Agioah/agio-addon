local Agio = _G.Agio or {}
_G.Agio = Agio

-- The Sniper's scan selection, as preferences (Core/ConfigSchema.lua, set in the Sniper window): which
-- categories, BiS classes and subcategories the scan reads. This file owns the shape, the sanitizers and the rules that
-- change a selection. It makes no client call and writes nothing: Config.ChangeSniperSelection applies a change,
-- the Sniper window edits it, and Agio_AH/Modules/SniperEngine.lua reads it.
--   sniperCategories    { [categoryId] = true }  a category is scanned when its id is true (default: none)
--   sniperBisClasses    { [token] = false }      a BiS class is NOT scanned when its token is false (missing: every class)
--   sniperSubCategories { [subId] = false }      a subcategory is NOT scanned when its id is false (missing: every one)
-- A selection, as the rules take it, is { categories = ..., bisClasses = ..., subCategories = ... } with those three maps.
---@class AgioSniperSelection
local SniperSelection = {}
Agio.SniperSelection = SniperSelection

local BIS_PARENT = "bis_leveling"

local function CopyMap(src)
	local out = {}
	if type(src) == "table" then
		for k, v in pairs(src) do
			out[k] = v
		end
	end
	return out
end

-- Keeps the entries whose value is `keep` (true for categories, false for the excluded maps) and the string keys only.
local function SanitizeMap(value, keep)
	local out = {}
	if type(value) == "table" then
		for k, v in pairs(value) do
			if type(k) == "string" and k ~= "" and v == keep then
				out[k] = v
			end
		end
	end
	return out
end

---@param value any
---@return table<string, boolean>
function SniperSelection.SanitizeCategories(value)
	return SanitizeMap(value, true)
end

---@param value any
---@return table<string, boolean>
function SniperSelection.SanitizeExcluded(value)
	return SanitizeMap(value, false)
end

--- The selection read from its three preferences (copies: the rules never edit the saved tables).
---@param categories table|nil
---@param bisClasses table|nil
---@param subCategories table|nil
---@return table
function SniperSelection.FromMaps(categories, bisClasses, subCategories)
	return {
		categories = CopyMap(categories),
		bisClasses = CopyMap(bisClasses),
		subCategories = CopyMap(subCategories),
	}
end

--- Whether one subcategory is scanned: every subcategory is, unless it is excluded.
---@param sel table
---@param subId string
---@return boolean
function SniperSelection.IsSubCategoryEnabled(sel, subId)
	return sel.subCategories == nil or sel.subCategories[subId] ~= false
end

--- Whether one BiS class is scanned: every class is, unless it is excluded.
---@param sel table
---@param token string
---@return boolean
function SniperSelection.IsBisClassEnabled(sel, token)
	return sel.bisClasses == nil or sel.bisClasses[token] ~= false
end

-- A category of the client's list (Query.GetCategories shape): { id, subCategories = { { id, ... } } }.
local function HasSubs(cat)
	return type(cat.subCategories) == "table" and #cat.subCategories > 0
end

local function FindCategory(cats, catId)
	if type(cats) ~= "table" then
		return nil
	end
	for i = 1, #cats do
		if cats[i] and cats[i].id == catId then
			return cats[i]
		end
	end
	return nil
end

--- Whether a category with subcategories still has one scanned.
---@param sel table
---@param cat table
---@return boolean
function SniperSelection.AnySubCategoryEnabled(sel, cat)
	if not HasSubs(cat) then
		return true
	end
	for i = 1, #cat.subCategories do
		if SniperSelection.IsSubCategoryEnabled(sel, cat.subCategories[i].id) then
			return true
		end
	end
	return false
end

--- Whether every subcategory of a category is scanned.
---@param sel table
---@param cat table
---@return boolean
function SniperSelection.AllSubCategoriesEnabled(sel, cat)
	if not HasSubs(cat) then
		return false
	end
	for i = 1, #cat.subCategories do
		if not SniperSelection.IsSubCategoryEnabled(sel, cat.subCategories[i].id) then
			return false
		end
	end
	return true
end

--- Whether one class of the BiS list is scanned. A flat dataset (no class list) has no class to exclude: the parent decides.
---@param sel table
---@param classes table[]|nil { token, ... }
---@return boolean
function SniperSelection.AnyBisClassEnabled(sel, classes)
	if type(classes) ~= "table" or #classes == 0 then
		return true
	end
	for i = 1, #classes do
		if SniperSelection.IsBisClassEnabled(sel, classes[i].token) then
			return true
		end
	end
	return false
end

-- Every rule below returns a new selection built from a copy: the one it receives is left as it is.
local function Next(sel)
	return {
		categories = CopyMap(sel.categories),
		bisClasses = CopyMap(sel.bisClasses),
		subCategories = CopyMap(sel.subCategories),
	}
end

--- Turns one category on or off. Turning the BiS parent on with every class excluded enables the whole category; turning a
--- category with subcategories on with none of them scanned scans all of them.
---@param sel table
---@param cats table[] the client's categories (Agio.MODULES.SniperEngine.GetCategories)
---@param catId string
---@param enabled boolean
---@param classes table[]|nil the BiS classes (token)
---@return table
function SniperSelection.SetCategory(sel, cats, catId, enabled, classes)
	if catId == nil then
		return Next(sel)
	end
	local out = Next(sel)
	if catId == BIS_PARENT and enabled and not SniperSelection.AnyBisClassEnabled(out, classes) then
		out.bisClasses = {}
	elseif enabled and catId ~= BIS_PARENT then
		local cat = FindCategory(cats, catId)
		if cat and HasSubs(cat) and not SniperSelection.AnySubCategoryEnabled(out, cat) then
			for i = 1, #cat.subCategories do
				out.subCategories[cat.subCategories[i].id] = nil
			end
		end
	end
	out.categories[catId] = enabled and true or nil
	return out
end

--- Turns every category on (the client's list, and the BiS parent when it has classes) or every category off.
---@param sel table
---@param cats table[]
---@param classes table[]|nil
---@param enabled boolean
---@return table
function SniperSelection.SetAllCategories(sel, cats, classes, enabled)
	local out = Next(sel)
	out.categories = {}
	if enabled then
		if type(cats) == "table" then
			for i = 1, #cats do
				local c = cats[i]
				if c and c.id ~= nil then
					out.categories[c.id] = true
				end
			end
		end
		out.subCategories = {}
		out.bisClasses = {}
		if type(classes) == "table" and #classes > 0 then
			out.categories[BIS_PARENT] = true
		end
	else
		out.subCategories = {}
		if type(cats) == "table" then
			for i = 1, #cats do
				local cat = cats[i]
				if cat and HasSubs(cat) then
					for j = 1, #cat.subCategories do
						out.subCategories[cat.subCategories[j].id] = false
					end
				end
			end
		end
		out.bisClasses = {}
		if type(classes) == "table" then
			for i = 1, #classes do
				out.bisClasses[classes[i].token] = false
			end
		end
	end
	return out
end

--- Scans one BiS class or leaves it out. Scanning one turns the BiS parent on; leaving out the last one turns it off.
---@param sel table
---@param classes table[]|nil
---@param token string
---@param enabled boolean
---@return table
function SniperSelection.SetBisClass(sel, classes, token, enabled)
	local out = Next(sel)
	if type(token) ~= "string" or token == "" then
		return out
	end
	if enabled then
		out.bisClasses[token] = nil
		out.categories[BIS_PARENT] = true
	else
		out.bisClasses[token] = false
		if not SniperSelection.AnyBisClassEnabled(out, classes) then
			out.categories[BIS_PARENT] = nil
		end
	end
	return out
end

--- Scans every BiS class, or none (and then the BiS parent is off).
---@param sel table
---@param classes table[]|nil
---@param enabled boolean
---@return table
function SniperSelection.SetAllBisClasses(sel, classes, enabled)
	local out = Next(sel)
	if enabled then
		out.bisClasses = {}
		out.categories[BIS_PARENT] = true
	else
		out.bisClasses = {}
		if type(classes) == "table" then
			for i = 1, #classes do
				out.bisClasses[classes[i].token] = false
			end
		end
		out.categories[BIS_PARENT] = nil
	end
	return out
end

--- Scans one subcategory or leaves it out. Scanning one turns its parent on; leaving out the last one turns the parent off.
---@param sel table
---@param cats table[]
---@param parentId string
---@param subId string
---@param enabled boolean
---@return table
function SniperSelection.SetSubCategory(sel, cats, parentId, subId, enabled)
	local out = Next(sel)
	if parentId == nil or subId == nil then
		return out
	end
	if enabled then
		out.subCategories[subId] = nil
		out.categories[parentId] = true
	else
		out.subCategories[subId] = false
		local cat = FindCategory(cats, parentId)
		if cat and not SniperSelection.AnySubCategoryEnabled(out, cat) then
			out.categories[parentId] = nil
		end
	end
	return out
end

--- Scans every subcategory of one category, or none (then the parent is off). A category without subcategories is turned on
--- or off as a whole.
---@param sel table
---@param cats table[]
---@param parentId string
---@param enabled boolean
---@return table
function SniperSelection.SetAllSubCategories(sel, cats, parentId, enabled)
	local cat = FindCategory(cats, parentId)
	if not cat or not HasSubs(cat) then
		return SniperSelection.SetCategory(sel, cats, parentId, enabled, nil)
	end
	local out = Next(sel)
	for i = 1, #cat.subCategories do
		local subId = cat.subCategories[i].id
		if enabled then
			out.subCategories[subId] = nil
		else
			out.subCategories[subId] = false
		end
	end
	out.categories[parentId] = enabled and true or nil
	return out
end

return SniperSelection
