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

-- The addon ships seven prebuilt lists: the raid consumables, the cloths, ores and herbs, and five cheap dungeon lists, one
-- per role (`card = "dungeon"`: the Welcome shows them on one card, a chip each). The other prebuilt lists (enchanting
-- materials, PvP consumables, bags and utilities) are published on the website (agioah.com). A list a player already loaded
-- from one of them stays in `shoppingLists` as an ordinary list: Sync walks only CATALOG, and KeyFromListId returns nil for
-- a key that is not here, so the list records no tombstone and nothing is re-created.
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
		key = "craft_mats",
		nameKey = "preset_list_craft_mats_name",
		descKey = "preset_list_craft_mats_desc",
		defaultSelected = true,
		items = {
			2589,  -- Linen Cloth
			2592,  -- Wool Cloth
			4306,  -- Silk Cloth
			4338,  -- Mageweave Cloth
			14047, -- Runecloth
			14256, -- Felcloth
			14342, -- Mooncloth
			2772,  -- Iron Ore
			3858,  -- Mithril Ore
			10620, -- Thorium Ore
			12359, -- Thorium Bar
			12360, -- Arcanite Bar
			8831,  -- Purple Lotus
			8838,  -- Sungrass
			8845,  -- Ghost Mushroom
			13463, -- Dreamfoil
			13464, -- Golden Sansam
			13465, -- Mountain Silversage
			13466, -- Plaguebloom
			13467, -- Icecap
			13468, -- Black Lotus
			4304,  -- Thick Leather
			8170,  -- Rugged Leather
			15407, -- Cured Rugged Hide
			7076,  -- Essence of Earth
			7078,  -- Essence of Fire
			7080,  -- Essence of Water
			7082,  -- Essence of Air
			12363, -- Arcane Crystal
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

---@param key string
---@return string[]
function PrebuiltLists.SampleNames(key)
	local preset = BY_KEY[key]
	if not preset then
		return {}
	end
	return CopyArray(preset.items)
end
