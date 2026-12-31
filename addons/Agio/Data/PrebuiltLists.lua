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

-- The addon ships six prebuilt lists: the raid consumables and five cheap dungeon lists, one per role (`card = "dungeon"`:
-- the Welcome shows them on one card, a chip each). A list a player already loaded from a key that is no longer here stays in
-- `shoppingLists` as an ordinary list: Sync walks only CATALOG, and KeyFromListId returns nil for a key that is not here, so
-- the list records no tombstone, nothing is re-created, and its name (`name`, and `names` when it was stored with them) stays.
-- The items are item ids only: a list holds no quantity and no price.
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
	{
		key = "dungeon_healer",
		card = "dungeon",
		roleKey = "preset_list_dungeon_healer_role",
		nameKey = "preset_list_dungeon_healer_name",
		items = {
			13443, -- Superior Mana Potion
			6149,  -- Greater Mana Potion
			20747, -- Lesser Mana Oil
			9179,  -- Elixir of Greater Intellect
			13931, -- Nightfin Soup
			3928,  -- Superior Healing Potion
			14530, -- Heavy Runecloth Bandage
		},
	},
	{
		key = "dungeon_tank",
		card = "dungeon",
		roleKey = "preset_list_dungeon_tank_role",
		nameKey = "preset_list_dungeon_tank_name",
		items = {
			13445,  -- Elixir of Greater Defense
			250334, -- Elixir of Fortitude
			13927,  -- Cooked Glossy Mightfish
			12404,  -- Dense Sharpening Stone
			12643,  -- Dense Weightstone
			3928,   -- Superior Healing Potion
			14530,  -- Heavy Runecloth Bandage
		},
	},
	{
		key = "dungeon_caster",
		card = "dungeon",
		roleKey = "preset_list_dungeon_caster_role",
		nameKey = "preset_list_dungeon_caster_name",
		items = {
			9155,  -- Arcane Elixir
			20746, -- Lesser Wizard Oil
			13443, -- Superior Mana Potion
			13931, -- Nightfin Soup
			3928,  -- Superior Healing Potion
			14530, -- Heavy Runecloth Bandage
		},
	},
	{
		key = "dungeon_ranged",
		card = "dungeon",
		roleKey = "preset_list_dungeon_ranged_role",
		nameKey = "preset_list_dungeon_ranged_name",
		items = {
			9187,  -- Elixir of Greater Agility
			13928, -- Grilled Squid
			6149,  -- Greater Mana Potion
			18042, -- Thorium Headed Arrow
			15997, -- Thorium Shells
			3928,  -- Superior Healing Potion
			14530, -- Heavy Runecloth Bandage
		},
	},
	{
		key = "dungeon_melee",
		card = "dungeon",
		roleKey = "preset_list_dungeon_melee_role",
		nameKey = "preset_list_dungeon_melee_name",
		items = {
			9187,  -- Elixir of Greater Agility
			9206,  -- Elixir of Greater Strength
			20452, -- Smoked Desert Dumplings
			12404, -- Dense Sharpening Stone
			12643, -- Dense Weightstone
			3928,  -- Superior Healing Potion
			14530, -- Heavy Runecloth Bandage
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

--- The name a prebuilt list takes when it is created: its own name in both languages, with one suffix when another list already
--- shows that name (BuyLists.FreeNames, one label per name). Without Agio_AH there is no window that shows the lists.
---@param raw table[]
---@param preset table
---@return string name
---@return { es: string, en: string }|nil names
local function NewNamesOf(raw, preset)
	local name, names = T(preset.nameKey), NamesOf(preset.nameKey)
	local BuyLists = Agio.MODULES and Agio.MODULES.BuyLists
	if not (BuyLists and type(BuyLists.FreeNames) == "function") then
		return name, names
	end
	local siblings = {}
	for i = 1, #raw do
		if type(raw[i]) == "table" then
			siblings[#siblings + 1] = raw[i]
		end
	end
	return BuyLists.FreeNames(siblings, name, names)
end

--- The one rule for the record of removed items of a ready-made list: an item the list holds (root or group) has no record,
--- one it does not hold is recorded as removed, so Sync does not add it again. Call it after items leave or enter a list, by
--- any way. Without `ids` it covers the list's original items (a rewrite or an undo). Does nothing for any other list, and
--- never syncs.
---@param store table|nil
---@param list table|nil a stored list
---@param ids number[]|nil
function PrebuiltLists.NoteItems(store, list, ids)
	local key = type(list) == "table" and PrebuiltLists.KeyFromListId(list.id) or nil
	if type(store) ~= "table" or not key then
		return
	end
	local state = PrebuiltLists.EnsureState(store)
	local held = CollectExistingItems(list)
	ids = ids or BY_KEY[key].items
	for i = 1, #ids do
		local id = tonumber(ids[i])
		local records = state.deletedItems[key]
		if id and held[id] then
			if records then
				records[id] = nil
			end
		elseif id and not (records and records[id]) then
			PrebuiltLists.RecordDeletedItem(store, key, id)
		end
	end
end

--- What the store records about one prebuilt list: whether it is ticked, deleted, and which items the player removed.
--- Reads the store only. RestoreState puts it back, for the undo of a deletion.
---@param store table|nil
---@param key string
---@return { enabled: boolean|nil, deleted: boolean|nil, items: table<number, boolean>|nil }
function PrebuiltLists.CaptureState(store, key)
	local state = PrebuiltLists.EnsureState(store)
	local items = nil
	if type(state.deletedItems[key]) == "table" then
		items = {}
		for id, value in pairs(state.deletedItems[key]) do
			items[id] = value
		end
	end
	return { enabled = state.enabled[key], deleted = state.deletedPresets[key], items = items }
end

---@param store table|nil
---@param key string
---@param saved { enabled: boolean|nil, deleted: boolean|nil, items: table<number, boolean>|nil }
function PrebuiltLists.RestoreState(store, key, saved)
	local state = PrebuiltLists.EnsureState(store)
	state.enabled[key] = saved.enabled
	state.deletedPresets[key] = saved.deleted
	local items = nil
	if saved.items then
		items = {}
		for id, value in pairs(saved.items) do
			items[id] = value
		end
	end
	state.deletedItems[key] = items
	if Agio.Log then
		Agio.Log("info", LOG, "preset.state_restored", "Restored the recorded state of a ready-made list", { preset = key })
	end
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
				local name, names = NewNamesOf(raw, preset)
				list = {
					id = listId,
					name = name,
					names = names,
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

--- The one rule for lists a load imports (Welcome and Settings): the session undo of the shopping lists keeps them. Only the
--- store the undo stack belongs to, and only while Agio_AH runs.
local function KeepInUndo(store, keys)
	local transfer = Agio.MODULES and Agio.MODULES.BuyListsTransfer
	if store ~= Agio.db or not (transfer and type(transfer.PreserveInUndo) == "function") then
		return
	end
	local ids = {}
	for i = 1, #keys do
		if PrebuiltLists.FindList(store, keys[i]) then
			ids[#ids + 1] = PrebuiltLists.PRESET_PREFIX .. keys[i]
		end
	end
	if #ids > 0 then
		transfer.PreserveInUndo(ids)
	end
end

--- Applies a selection (the Welcome, or Import): enables selected presets, clears their deleted mark, and runs Sync. The record
--- of removed items is cleared only for a list that was missing (a confirmed Reset clears its own).
--- Unchecked presets are left untouched so existing player lists are never deleted. The lists it imports (the player did not
--- have them) stay through the undo of older edits.
---@param store table|nil
---@param selection table<string, boolean>|nil
---@return table { created = integer, merged = integer }
function PrebuiltLists.ApplySelection(store, selection)
	if type(store) ~= "table" or type(selection) ~= "table" then
		return { created = 0, merged = 0 }
	end
	local state = PrebuiltLists.EnsureState(store)
	local imported = {}
	for i = 1, #CATALOG do
		local key = CATALOG[i].key
		if selection[key] == true then
			if not PrebuiltLists.IsPresent(store, key) then
				imported[#imported + 1] = key
				-- Only a list that is missing comes back complete: the items removed from one that is there stay out.
				state.deletedItems[key] = nil
			end
			state.enabled[key] = true
			state.deletedPresets[key] = nil
		end
	end
	local result = PrebuiltLists.Sync(store)
	KeepInUndo(store, imported)
	return result
end

--- The lists the player has now, by key: a list is `true` when it is ticked on this account (enabled) and the player has not
--- deleted it. Reads the store only; a missing state means nothing is created.
---@param store table|nil
---@return table<string, boolean>
function PrebuiltLists.CreatedSelection(store)
	local sel = {}
	local state = type(store) == "table" and store.shoppingListPresets or nil
	for i = 1, #CATALOG do
		local key = CATALOG[i].key
		local enabled = type(state) == "table" and type(state.enabled) == "table" and state.enabled[key] == true
		local deleted = type(state) == "table" and type(state.deletedPresets) == "table" and state.deletedPresets[key] == true
		sel[key] = enabled and not deleted
	end
	return sel
end

--- The stored list of a prebuilt key, or nil when the player does not have it. Reads the store only.
---@param store table|nil
---@param key string
---@return table|nil
function PrebuiltLists.FindList(store, key)
	if type(store) ~= "table" or type(store.shoppingLists) ~= "table" or not BY_KEY[key] then
		return nil
	end
	return FindListById(store.shoppingLists, PrebuiltLists.PRESET_PREFIX .. key)
end

--- True when the player has the prebuilt list: it is stored (an undo can bring back a list that was recorded as deleted), or it
--- is ticked and not deleted, so the next Sync creates it.
---@param store table|nil
---@param key string
---@return boolean
function PrebuiltLists.IsPresent(store, key)
	return PrebuiltLists.FindList(store, key) ~= nil or PrebuiltLists.CreatedSelection(store)[key] == true
end

--- Imports the given prebuilt lists, complete, on the player's request. A list the player has is left as it is: only Reset
--- changes it.
---@param store table|nil
---@param keys string[]
---@return integer created
function PrebuiltLists.Import(store, keys)
	local selection = {}
	for i = 1, #keys do
		if not PrebuiltLists.IsPresent(store, keys[i]) then
			selection[keys[i]] = true
		end
	end
	local created = PrebuiltLists.ApplySelection(store, selection).created
	if Agio.Log then
		Agio.Log("info", LOG, "import.done", "Imported prebuilt shopping lists", { requested = #keys, created = created })
	end
	return created
end

--- True when resetting `key` would lose player changes on the stored list: an added or removed item, a different order,
--- any group (even empty), any extra key on the items table, or any field on an item other than `id`. A renamed list alone
--- is not a loss (Reset keeps its name). Pure: reads the store only.
---@param store table|nil
---@param key string
---@return boolean
function PrebuiltLists.WouldLoseChanges(store, key)
	local preset = BY_KEY[key]
	if type(store) ~= "table" or not preset then
		return false
	end
	local list = PrebuiltLists.FindList(store, key)
	if not list then
		return false
	end
	if list.groups ~= nil then
		if type(list.groups) ~= "table" or next(list.groups) ~= nil then
			return true
		end
	end
	if type(list.items) ~= "table" or #list.items ~= #preset.items then
		return true
	end
	local count = 0
	for k in pairs(list.items) do
		if type(k) ~= "number" or k < 1 or k > #preset.items or k % 1 ~= 0 then
			return true
		end
		count = count + 1
	end
	if count ~= #preset.items then
		return true
	end
	for i = 1, #preset.items do
		local rec = list.items[i]
		if type(rec) ~= "table" or rec.id ~= preset.items[i] then
			return true
		end
		for field in pairs(rec) do
			if field ~= "id" then
				return true
			end
		end
	end
	return false
end

--- Puts a prebuilt list back to its original items, in their order, on the player's request: the items the player added, the
--- changes and the groups are gone, and the removed items are no longer recorded. The list keeps its table, its place and its
--- name; no other list is read or written.
---@param store table|nil
---@param key string
---@return boolean ok false when the key is not in the catalog or there is no store
function PrebuiltLists.Reset(store, key)
	local preset = BY_KEY[key]
	if type(store) ~= "table" or not preset then
		return false
	end
	local state = PrebuiltLists.EnsureState(store)
	state.enabled[key] = true
	state.deletedPresets[key] = nil
	state.deletedItems[key] = nil
	local list = PrebuiltLists.FindList(store, key)
	if list then
		local items = {}
		for i = 1, #preset.items do
			items[i] = { id = preset.items[i] }
		end
		list.items = items
		list.groups = {}
	else
		PrebuiltLists.Sync(store)
	end
	if Agio.Log then
		Agio.Log("info", LOG, "reset.done", "Prebuilt shopping list reset to its original items", {
			preset = key,
			items = #preset.items,
		})
	end
	return true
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
