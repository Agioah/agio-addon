local Agio = _G.Agio or {}
_G.Agio = Agio

-- Curated prebuilt shopping lists for WoW Forever (1.60) and silent merge + tombstone engine.
-- Option 1: deleted presets and deleted items inside a preset are recorded as tombstones in
-- `Agio.db.shoppingListPresets` so future addon updates never resurrect what the player removed.
local PrebuiltLists = {}
Agio.PrebuiltLists = PrebuiltLists

local LOG = "addon.prebuilt_lists"
PrebuiltLists.PRESET_PREFIX = "preset:"

local function T(key)
	if Agio.Strings and type(Agio.Strings.T) == "function" then
		return Agio.Strings.T("welcome", key)
	end
	return key
end

--- The names of a prebuilt list in both languages (issue #102): { es, en } from its string key, or nil when one is missing.
---@param key string
---@return { es: string, en: string }|nil
local function NamesOf(key)
	if not (Agio.Strings and type(Agio.Strings.Entry) == "function") then
		return nil
	end
	local entry = Agio.Strings.Entry("welcome", key)
	if not entry or type(entry.es) ~= "string" or entry.es == "" or type(entry.en) ~= "string" or entry.en == "" then
		return nil
	end
	return { es = entry.es, en = entry.en }
end

local function CopyArray(src)
	local out = {}
	for i = 1, #src do
		out[i] = src[i]
	end
	return out
end

-- Only the raid consumables are in the addon. The other five lists (enchanting materials, cloths, ores and herbs,
-- leveling BiS gear, PvP consumables, bags and utilities) are published on the website (agioah.com). A list a player
-- already loaded from one of them stays in `shoppingLists` as an ordinary list: Sync walks only CATALOG, and
-- KeyFromListId returns nil for a key that is not here, so the list records no tombstone and nothing is re-created.
local CATALOG = {
	{
		key = "raid_consumes",
		nameKey = "preset_list_raid_consumes_name",
		descKey = "preset_list_raid_consumes_desc",
		recommended = true,
		defaultSelected = true,
		items = {
			13510, -- Flask of the Titans
			13511, -- Flask of Distilled Wisdom
			13512, -- Flask of Supreme Power
			13452, -- Elixir of the Mongoose
			13454, -- Greater Arcane Elixir
			9155,  -- Arcane Elixir
			9264,  -- Elixir of Shadow Power
			21546, -- Elixir of Holy Power
			13445, -- Elixir of Greater Defense
			250334, -- Elixir of Fortitude
			13447, -- Elixir of the Sages
			13442, -- Mighty Rage Potion
			13446, -- Major Healing Potion
			13444, -- Major Mana Potion
			13457, -- Greater Fire Protection Potion
			13456, -- Greater Frost Protection Potion
			13458, -- Greater Nature Protection Potion
			13459, -- Greater Shadow Protection Potion
			12404, -- Dense Sharpening Stone
			20452, -- Smoked Desert Dumplings
			13928, -- Grilled Squid
			20520, -- Dark Rune
			12820, -- Winterfall Firewater
		},
	},
}

local BY_KEY = {}
for i = 1, #CATALOG do
	BY_KEY[CATALOG[i].key] = CATALOG[i]
end

---@return table[]
function PrebuiltLists.Catalog()
	return CATALOG
end

---@param key string|nil
---@return table|nil
function PrebuiltLists.ByKey(key)
	if type(key) ~= "string" then
		return nil
	end
	return BY_KEY[key]
end

---@param listId string|nil
---@return string|nil
function PrebuiltLists.KeyFromListId(listId)
	if type(listId) ~= "string" then
		return nil
	end
	local prefix = PrebuiltLists.PRESET_PREFIX
	if listId:sub(1, #prefix) ~= prefix then
		return nil
	end
	local key = listId:sub(#prefix + 1)
	if BY_KEY[key] then
		return key
	end
	return nil
end

---@return table<string, boolean>
function PrebuiltLists.DefaultSelection()
	local sel = {}
	for i = 1, #CATALOG do
		local entry = CATALOG[i]
		sel[entry.key] = entry.defaultSelected == true
	end
	return sel
end

---@param store table|nil
---@return table
function PrebuiltLists.EnsureState(store)
	if type(store) ~= "table" then
		return { enabled = {}, deletedPresets = {}, deletedItems = {} }
	end
	local state = store.shoppingListPresets
	if type(state) ~= "table" then
		state = {}
		store.shoppingListPresets = state
	end
	if type(state.enabled) ~= "table" then
		state.enabled = {}
	end
	if type(state.deletedPresets) ~= "table" then
		state.deletedPresets = {}
	end
	if type(state.deletedItems) ~= "table" then
		state.deletedItems = {}
	end
	return state
end

---@param store table|nil
---@param presetKey string|nil
function PrebuiltLists.RecordDeletedPreset(store, presetKey)
	if type(store) ~= "table" or type(presetKey) ~= "string" or not BY_KEY[presetKey] then
		return
	end
	local state = PrebuiltLists.EnsureState(store)
	state.deletedPresets[presetKey] = true
	state.enabled[presetKey] = nil
	if Agio.Log then
		Agio.Log("info", LOG, "preset.tombstone", "Recorded deleted preset tombstone", { preset = presetKey })
	end
end

---@param store table|nil
---@param presetKey string|nil
---@param itemId number|nil
function PrebuiltLists.RecordDeletedItem(store, presetKey, itemId)
	local id = tonumber(itemId)
	if type(store) ~= "table" or type(presetKey) ~= "string" or not BY_KEY[presetKey] or not id then
		return
	end
	local state = PrebuiltLists.EnsureState(store)
	if type(state.deletedItems[presetKey]) ~= "table" then
		state.deletedItems[presetKey] = {}
	end
	state.deletedItems[presetKey][id] = true
	if Agio.Log then
		Agio.Log("info", LOG, "item.tombstone", "Recorded deleted preset item tombstone", {
			preset = presetKey,
			itemId = id,
		})
	end
end

local function CollectExistingItems(list)
	local seen = {}
	if type(list.items) == "table" then
		for i = 1, #list.items do
			local rec = list.items[i]
			if type(rec) == "table" and type(rec.id) == "number" then
				seen[rec.id] = true
			end
		end
	end
	if type(list.groups) == "table" then
		for g = 1, #list.groups do
			local grp = list.groups[g]
			if type(grp) == "table" and type(grp.items) == "table" then
				for i = 1, #grp.items do
					local rec = grp.items[i]
					if type(rec) == "table" and type(rec.id) == "number" then
						seen[rec.id] = true
					end
				end
			end
		end
	end
	return seen
end

local function EnsureStoreLists(store)
	if type(store.shoppingLists) ~= "table" then
		store.shoppingLists = {}
	end
	local raw = store.shoppingLists
	local hasFav = false
	for i = 1, #raw do
		if type(raw[i]) == "table" and raw[i].id == "favorites" then
			hasFav = true
			break
		end
	end
	if not hasFav then
		table.insert(raw, 1, { id = "favorites", items = {}, groups = {} })
	end
	return raw
end

local function FindListById(raw, id)
	for i = 1, #raw do
		if type(raw[i]) == "table" and raw[i].id == id then
			return raw[i]
		end
	end
	return nil
end

--- Silently creates missing enabled preset lists and merges new preset items not blocked by tombstones.
---@param store table|nil
---@return table { created = integer, merged = integer }
function PrebuiltLists.Sync(store)
	local result = { created = 0, merged = 0 }
	if type(store) ~= "table" then
		return result
	end
	local state = PrebuiltLists.EnsureState(store)
	local raw = nil
	for i = 1, #CATALOG do
		local preset = CATALOG[i]
		local key = preset.key
		if state.enabled[key] == true and not state.deletedPresets[key] then
			raw = raw or EnsureStoreLists(store)
			local listId = PrebuiltLists.PRESET_PREFIX .. key
			local list = FindListById(raw, listId)
			if not list then
				list = {
					id = listId,
					name = T(preset.nameKey),
					names = NamesOf(preset.nameKey),
					items = {},
					groups = {},
				}
				raw[#raw + 1] = list
				result.created = result.created + 1
			end
			list.items = type(list.items) == "table" and list.items or {}
			list.groups = type(list.groups) == "table" and list.groups or {}
			local seen = CollectExistingItems(list)
			local deleted = type(state.deletedItems[key]) == "table" and state.deletedItems[key] or {}
			for j = 1, #preset.items do
				local itemId = preset.items[j]
				if not seen[itemId] and not deleted[itemId] then
					list.items[#list.items + 1] = { id = itemId }
					seen[itemId] = true
					result.merged = result.merged + 1
				end
			end
		end
	end
	if (result.created > 0 or result.merged > 0) and Agio.Log then
		Agio.Log("info", LOG, "sync.done", "Synchronized prebuilt shopping lists", result)
	end
	return result
end

--- Applies a Welcome selection: enables selected presets, clears their tombstones, and runs Sync.
--- Unchecked presets are left untouched so existing player lists are never deleted.
---@param store table|nil
---@param selection table<string, boolean>|nil
---@return table { created = integer, merged = integer }
function PrebuiltLists.ApplySelection(store, selection)
	if type(store) ~= "table" or type(selection) ~= "table" then
		return { created = 0, merged = 0 }
	end
	local state = PrebuiltLists.EnsureState(store)
	for i = 1, #CATALOG do
		local key = CATALOG[i].key
		if selection[key] == true then
			state.enabled[key] = true
			state.deletedPresets[key] = nil
			state.deletedItems[key] = nil
		end
	end
	return PrebuiltLists.Sync(store)
end

---@param key string
---@return string[]
function PrebuiltLists.SampleNames(key)
	local preset = BY_KEY[key]
	if not preset then
		return {}
	end
	return CopyArray(preset.items)
end
