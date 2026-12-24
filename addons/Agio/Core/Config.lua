local Agio = _G.Agio or {}
_G.Agio = Agio

-- Store and validation of AgioDB against Agio.ConfigSchema, plus the CONFIG_CHANGED emission.
-- What exists (keys, defaults, bounds, tooltip catalog, exclusive groups) is declared in Core/ConfigSchema.lua, and the keys
-- of an optional module join it through AddModuleSchema while the module is registered.
local Schema = Agio.ConfigSchema

local Config = {}
Agio.Config = Config

local TOOLTIP_LINE_BY_KEY = {}
for i = 1, #Schema.TOOLTIP_LINES do
	TOOLTIP_LINE_BY_KEY[Schema.TOOLTIP_LINES[i].key] = Schema.TOOLTIP_LINES[i]
end

local function DeepCopy(src)
	if type(src) ~= "table" then
		return src
	end
	local dst = {}
	for k, v in pairs(src) do
		dst[k] = DeepCopy(v)
	end
	return dst
end

local function ClampNumber(val, lo, hi, fallback)
	local n = tonumber(val)
	if not n then
		return fallback
	end
	if n < lo then return lo end
	if n > hi then return hi end
	return n
end

--- Validates a value against the field declared for `key`. Keys without bounds pass through untouched.
---@param key string
---@param value any
---@return any
function Config.Sanitize(key, value)
	local field = Schema.BY_KEY[key]
	if not field then
		return value
	end
	if field.sanitize then
		-- A table preference with its own validation (Core/PriceDownload.lua): it returns the valid value.
		return field.sanitize(value)
	end
	if field.booleanMap then
		-- A map of named booleans (default defines the names): unknown names are dropped, missing or non-boolean ones
		-- take their default.
		local src = type(value) == "table" and value or {}
		local out = {}
		for name, default in pairs(field.default) do
			local v = src[name]
			if type(v) == "boolean" then
				out[name] = v
			else
				out[name] = default
			end
		end
		return out
	end
	if field.min == nil or field.max == nil then
		return value
	end
	local fallback = field.fallback or field.default
	local n = ClampNumber(value, field.min, field.max, fallback)
	if field.integer then
		n = ClampNumber(math.floor(n + 0.5), field.min, field.max, fallback)
	end
	if field.step then
		-- Snapped to min + k * step, rounded to 1e-6 so 0.3 + 10 * 0.05 is saved as 0.8, not 0.80000000000000004.
		local k = math.floor((n - field.min) / field.step + 0.5)
		n = ClampNumber(math.floor((field.min + k * field.step) * 1000000 + 0.5) / 1000000, field.min, field.max, fallback)
	end
	return n
end

-- LANGUAGE_CHANGED, once per real change of the language of the texts (Strings.SyncLanguage). Emitted after CONFIG_CHANGED.
local function EmitLanguageIfChanged()
	if not (Agio.Strings and Agio.Strings.SyncLanguage and Agio.Events and Agio.Events.Emit) then
		return
	end
	local lang = Agio.Strings.SyncLanguage()
	if lang == nil then
		return
	end
	local ev = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.LANGUAGE_CHANGED)
		or "LANGUAGE_CHANGED"
	Agio.Log("info", "config", "language.change", "Interface language changed", { lang = lang })
	Agio.Events.Emit(ev, lang)
end

local function EmitConfigChanged(key, value)
	if not (Agio.Events and Agio.Events.Emit) then
		return
	end
	local ev = (Agio.Contracts and Agio.Contracts.EVENTS and Agio.Contracts.EVENTS.CONFIG_CHANGED)
		or "CONFIG_CHANGED"
	Agio.Events.Emit(ev, key, value)
	if key == "uiLanguage" then
		EmitLanguageIfChanged()
	end
end

-- Personal data (the state pages: hidden items, window layout, favorites, mail memory...) is logged by key only.
local function IsPersonalKey(key)
	local field = Schema.BY_KEY[key]
	return field ~= nil and field.page == Agio.Enums.ConfigPage.STATE
end

local SUMMARY_MAX_ENTRIES = 12

-- A short text of a value for the log: scalars as they are, tables as sorted `key=value` pairs (capped).
local function SummarizeValue(value)
	if type(value) ~= "table" then
		return value
	end
	local keys = {}
	for k in pairs(value) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
	local parts = {}
	for i = 1, math.min(#keys, SUMMARY_MAX_ENTRIES) do
		local k = keys[i]
		local v = value[k]
		parts[#parts + 1] = tostring(k) .. "=" .. (type(v) == "table" and "table" or tostring(v))
	end
	return table.concat(parts, ",")
end

--- The one place where a configuration value changes: logs `config.change` (and `tooltip.visibility` for the tooltip
--- switches) at info, then emits CONFIG_CHANGED. An unchanged scalar is emitted but not logged.
---@param key string
---@param old any
---@param new any
local function CommitChange(key, old, new)
	if type(new) ~= "table" and old == new then
		EmitConfigChanged(key, new)
		return
	end
	local data = { key = key }
	if IsPersonalKey(key) then
		data.personal = true
	else
		data.old = SummarizeValue(old)
		data.new = SummarizeValue(new)
	end
	Agio.Log("info", "config", "config.change", "Configuration value changed", data)
	if key:sub(1, 11) == "tooltipShow" then
		Agio.Log("info", "config", "tooltip.visibility", "Tooltip visibility changed", { key = key, value = new })
	end
	EmitConfigChanged(key, new)
end

local function SanitizeTooltipOrder(raw)
	local clean = {}
	local seen = {}
	if type(raw) == "table" then
		for i = 1, #raw do
			local k = raw[i]
			if type(k) == "string" and TOOLTIP_LINE_BY_KEY[k] and not seen[k] then
				seen[k] = true
				clean[#clean + 1] = k
			end
		end
	end
	for i = 1, #Schema.TOOLTIP_LINES do
		local k = Schema.TOOLTIP_LINES[i].key
		if not seen[k] then
			seen[k] = true
			clean[#clean + 1] = k
		end
	end
	return clean
end

local function ApplyDefaults(target, defaults)
	for k, v in pairs(defaults) do
		if target[k] == nil then
			target[k] = DeepCopy(v)
		elseif type(v) == "table" and type(target[k]) == "table" then
			ApplyDefaults(target[k], v)
		end
	end
end

-- The defaults of every declared key: the core's, plus those of the registered modules (AddModuleSchema). Rebuilt whenever
-- the schema changes, so a module that is not registered has no default and its key is not written.
local DEFAULTS = {}

local function RebuildDefaults()
	for k in pairs(DEFAULTS) do
		DEFAULTS[k] = nil
	end
	for i = 1, #Schema.FIELDS do
		local field = Schema.FIELDS[i]
		if field.default ~= nil then
			DEFAULTS[field.key] = field.default
		end
	end
end

RebuildDefaults()

---@param db table AgioDB
---@param fields TWConfigField[]
local function SanitizeFields(db, fields)
	for i = 1, #fields do
		local field = fields[i]
		if (field.min ~= nil and field.max ~= nil) or field.booleanMap or field.sanitize then
			db[field.key] = Config.Sanitize(field.key, db[field.key])
		end
	end
end

-- Exactly one key of an exclusive group is on: the preferred one if the saved profile has it on, else the fallback.
local function NormalizeExclusiveGroups(db)
	for i = 1, #Schema.EXCLUSIVE_GROUPS do
		local group = Schema.EXCLUSIVE_GROUPS[i]
		local preferredOn = db[group.preferred] == true
		for j = 1, #group.keys do
			db[group.keys[j]] = (group.keys[j] == group.preferred) == preferredOn
		end
		if not preferredOn then
			db[group.fallback] = true
		end
	end
end

--- The saved AgioDB table (Agio.db), loaded on first use. A store that is still missing after Init is logged as an
--- error and raised: it is never replaced by a throwaway table.
---@return table
function Config.Store()
	if not Agio.db then
		Config.Init()
	end
	if type(Agio.db) ~= "table" then
		Agio.Log("error", "config", "store.missing", "AgioDB is not loaded")
		error("AgioDB is not loaded", 2)
	end
	return Agio.db
end

function Config.Init()
	if type(_G.AgioDB) ~= "table" then
		_G.AgioDB = {}
	end
	-- The price history is not created here: it lives in AgioHistoryStore (Agio_History, loaded on demand).
	if type(_G.AgioLogDB) ~= "table" then
		_G.AgioLogDB = { schema = 3, days = {} }
	end

	local db = _G.AgioDB
	RebuildDefaults()
	ApplyDefaults(db, DEFAULTS)
	db.tooltipLineOrder = SanitizeTooltipOrder(db.tooltipLineOrder)
	SanitizeFields(db, Schema.FIELDS)
	NormalizeExclusiveGroups(db)
	Agio.db = db
	Agio.logDB = _G.AgioLogDB
	-- The saved language may differ from the client's: the first sync makes the texts follow it (LANGUAGE_CHANGED).
	EmitLanguageIfChanged()
end

--- Adds the schema of a registered module: its fields join the schema and its defaults are kept. A store that is already
--- loaded gets the module's defaults at once; otherwise Init applies them. Returns nil when the schema is added, or the
--- reason it is refused (nothing is changed then).
---@param moduleKey string
---@param fields TWConfigField[]
---@return string|nil reason
function Config.AddModuleSchema(moduleKey, fields)
	if Schema.MODULE_FIELDS[moduleKey] ~= nil then
		return "module " .. moduleKey .. " already has a schema"
	end
	local reason = Schema.CheckModuleFields(fields)
	if reason then
		return reason
	end
	Schema.AddModuleFields(moduleKey, fields)
	RebuildDefaults()
	if Agio.db then
		local moduleDefaults = {}
		for i = 1, #fields do
			moduleDefaults[fields[i].key] = fields[i].default
		end
		ApplyDefaults(Agio.db, moduleDefaults)
		SanitizeFields(Agio.db, fields)
	end
	Agio.Log("info", "config", "config.module", "Module configuration added", {
		module = moduleKey,
		keys = #fields,
		loaded = Agio.db ~= nil,
	})
	return nil
end

--- Offline tests: takes every module schema away (fields and defaults) and returns it, so a test can run with the core
--- schema only. RestoreModuleSchemasForTests gives them back. Nothing else calls these.
---@return table snapshot
function Config.TakeModuleSchemasForTests()
	local snap = { order = {}, fields = {} }
	for i, key in ipairs(Schema.MODULE_ORDER) do
		snap.order[i] = key
	end
	for key, fields in pairs(Schema.MODULE_FIELDS) do
		snap.fields[key] = fields
	end
	Schema.SetModules({}, {})
	RebuildDefaults()
	return snap
end

---@param snap table the value TakeModuleSchemasForTests returned
function Config.RestoreModuleSchemasForTests(snap)
	Schema.SetModules(snap.order, snap.fields)
	RebuildDefaults()
end

---@param key string
---@return any
function Config.Get(key)
	if Agio.db and Agio.db[key] ~= nil then
		if key == "tooltipLineOrder" then
			return Config.GetTooltipLineOrder()
		end
		return Agio.db[key]
	end
	return DeepCopy(DEFAULTS[key])
end

---@param key string
---@param value any
function Config.Set(key, value)
	if not Agio.db then
		Config.Init()
	end
	local group = Schema.GetExclusiveGroup(key)
	if group then
		-- One atomic write: turning one key on turns the other off, and the other way around.
		local on = value == true
		local other = (group.keys[1] == key) and group.keys[2] or group.keys[1]
		local oldKey, oldOther = Agio.db[key], Agio.db[other]
		Agio.db[key] = on
		Agio.db[other] = not on
		CommitChange(other, oldOther, Agio.db[other])
		CommitChange(key, oldKey, on)
		return
	end
	value = Config.Sanitize(key, value)
	local old = Agio.db[key]
	Agio.db[key] = value
	CommitChange(key, old, value)
end

local SNIPER_SELECTION_KEYS = {
	{ field = "categories", key = "sniperCategories" },
	{ field = "bisClasses", key = "sniperBisClasses" },
	{ field = "subCategories", key = "sniperSubCategories" },
}

-- Whether two selection maps hold the same entries.
local function SameMap(a, b)
	a, b = a or {}, b or {}
	for k, v in pairs(a) do
		if b[k] ~= v then return false end
	end
	for k, v in pairs(b) do
		if a[k] ~= v then return false end
	end
	return true
end

--- Applies one change of the Sniper's scan selection (Core/SniperSelection.lua). `change(sel)` returns the new selection built
--- from the one it gets, which it must not edit. Only the preferences whose map differs are written, each through Config.Set
--- (sanitized, one CONFIG_CHANGED per key); the engine restarts its scan on them.
---@param change fun(sel: table): table
function Config.ChangeSniperSelection(change)
	if not Agio.db then
		Config.Init()
	end
	local current = {
		categories = Config.Get("sniperCategories"),
		bisClasses = Config.Get("sniperBisClasses"),
		subCategories = Config.Get("sniperSubCategories"),
	}
	local nextSel = change(current)
	for i = 1, #SNIPER_SELECTION_KEYS do
		local item = SNIPER_SELECTION_KEYS[i]
		if not SameMap(current[item.field], nextSel[item.field]) then
			Config.Set(item.key, nextSel[item.field])
		end
	end
end

---@return TWTooltipLineDef[]
function Config.GetTooltipLineCatalog()
	return Schema.TOOLTIP_LINES
end

---@return string[]
function Config.GetTooltipLineOrder()
	if not Agio.db then
		Config.Init()
	end
	local clean = SanitizeTooltipOrder(Agio.db.tooltipLineOrder)
	Agio.db.tooltipLineOrder = clean
	local copy = {}
	for i = 1, #clean do
		copy[i] = clean[i]
	end
	return copy
end

---@param list string[]
---@return boolean
function Config.SetTooltipLineOrder(list)
	if type(list) ~= "table" then
		return false
	end
	local current = Config.GetTooltipLineOrder()
	local clean = SanitizeTooltipOrder(list)
	local changed = (#clean ~= #current)
	if not changed then
		for i = 1, #clean do
			if clean[i] ~= current[i] then
				changed = true
				break
			end
		end
	end
	if not changed then
		return false
	end
	local old = Agio.db.tooltipLineOrder
	Agio.db.tooltipLineOrder = clean
	Agio.Log("info", "config", "tooltip.order", "Tooltip line order updated", { count = #clean })
	CommitChange("tooltipLineOrder", old, clean)
	return true
end

---@param fromIdx number
---@param toIdx number
---@return boolean
function Config.MoveTooltipLine(fromIdx, toIdx)
	local order = Config.GetTooltipLineOrder()
	local n = #order
	local src = math.floor(tonumber(fromIdx) or 0)
	local dst = math.floor(tonumber(toIdx) or 0)
	if src < 1 or src > n or dst < 1 or dst > n or src == dst then
		return false
	end
	local key = table.remove(order, src)
	table.insert(order, dst, key)
	return Config.SetTooltipLineOrder(order)
end

function Config.ResetTooltipLines()
	if not Agio.db then
		Config.Init()
	end
	local order = {}
	for i = 1, #Schema.TOOLTIP_LINES do
		local def = Schema.TOOLTIP_LINES[i]
		local old = Agio.db[def.cfgKey]
		Agio.db[def.cfgKey] = def.default
		CommitChange(def.cfgKey, old, def.default)
		order[i] = def.key
	end
	local oldOrder = Agio.db.tooltipLineOrder
	Agio.db.tooltipLineOrder = order
	Agio.Log("info", "config", "tooltip.reset", "Tooltip lines and order reset to defaults")
	CommitChange("tooltipLineOrder", oldOrder, order)
end

---@param layoutKey string
---@return table|nil
function Config.GetLayout(layoutKey)
	if not Agio.db or type(Agio.db.windowLayout) ~= "table" then
		return nil
	end
	return Agio.db.windowLayout[layoutKey]
end

--- Stores the layout of a window. The given fields are merged into the stored table, so a window that keeps its own
--- state beside its position and size (the farm widget keeps its mode) does not lose it on a move or a resize.
---@param layoutKey string
---@param layout table
function Config.SaveLayout(layoutKey, layout)
	if not Agio.db then
		Config.Init()
	end
	local stored = Agio.db.windowLayout[layoutKey]
	if type(stored) ~= "table" then
		stored = {}
		Agio.db.windowLayout[layoutKey] = stored
	end
	for k, v in pairs(layout) do
		stored[k] = v
	end
end

-- ============================================================================
-- Hidden items: state, not preferences. Each list is a set by item id stored in its own field: ahHiddenSellItems (Auction
-- House Sell tab) and ahHiddenTopSellers (Buy tab, "Más vendidos"). A module's own set (dealsHiddenItems, Arbitrage) is bound
-- through Config.HiddenItemSet. The lists are account-wide (Agio.db). The helpers take the field and the scope name the log
-- events carry; the public functions bind them.
-- ============================================================================

local SELL_HIDDEN_FIELD = "ahHiddenSellItems"
local TOP_SELLERS_HIDDEN_FIELD = "ahHiddenTopSellers"

local function HiddenMapOf(field)
	if not Agio.db then
		Config.Init()
	end
	if type(Agio.db[field]) ~= "table" then
		Agio.db[field] = {}
	end
	return Agio.db[field]
end

local function NormalizeItemID(itemID)
	local id = tonumber(itemID)
	if not id or id <= 0 then
		return nil
	end
	return math.floor(id)
end

-- The name stored with a hidden item: the name it was hidden with. Nothing is stored when that is only the label of an
-- unknown item ("Objeto #<id>"): the label is resolved in the client language when it is read.
---@param name any
---@param id number
---@return string|nil
local function NameToStore(name, id)
	if Agio.ItemKey.IsPlaceholderName(name, id) then
		return nil
	end
	return name
end

-- The name shown for a hidden item: the stored name, or the localized label of the item when no name is kept.
---@param stored any
---@param id number
---@return string
local function NameToShow(stored, id)
	if stored == nil or stored == "" then
		return Agio.ItemKey.NumberLabel(id)
	end
	return stored
end

---@param field string
---@param scope string
---@param itemID number
---@param name string|nil
---@return boolean
local function HideIn(field, scope, itemID, name)
	local id = NormalizeItemID(itemID)
	if not id then
		return false
	end
	local map = HiddenMapOf(field)
	local now = (type(_G.time) == "function" and _G.time()) or 0
	map[id] = {
		name = NameToStore(name, id),
		hiddenAt = now,
	}
	Agio.Log("info", "config", scope .. ".hide", "Item hidden from list", { list = scope, itemID = id })
	CommitChange(field, nil, map)
	return true
end

---@param field string
---@param scope string
---@param itemID number
---@return boolean
local function UnhideIn(field, scope, itemID)
	local id = NormalizeItemID(itemID)
	if not id then
		return false
	end
	local map = HiddenMapOf(field)
	if map[id] == nil then
		return false
	end
	map[id] = nil
	Agio.Log("info", "config", scope .. ".unhide", "Item restored to list", { list = scope, itemID = id })
	CommitChange(field, nil, map)
	return true
end

---@param field string
---@param scope string
---@return integer restoredCount
local function RestoreAllIn(field, scope)
	local map = HiddenMapOf(field)
	local count = 0
	for id in pairs(map) do
		map[id] = nil
		count = count + 1
	end
	if count > 0 then
		Agio.Log("info", "config", scope .. ".restoreAll", "Restored all hidden items of the list", { list = scope, count = count })
		CommitChange(field, nil, map)
	end
	return count
end

---@param field string
---@param itemID number
---@return boolean
local function IsHiddenIn(field, itemID)
	local id = NormalizeItemID(itemID)
	if not id then
		return false
	end
	local map = Agio.db and Agio.db[field]
	return type(map) == "table" and map[id] ~= nil
end

---@param field string
---@return table[]
local function GetHiddenIn(field)
	local map = HiddenMapOf(field)
	local out = {}
	for id, entry in pairs(map) do
		if type(entry) == "table" then
			out[#out + 1] = {
				itemID = id,
				name = NameToShow(entry.name, id),
				hiddenAt = tonumber(entry.hiddenAt) or 0,
			}
		end
	end
	table.sort(out, function(a, b)
		if a.hiddenAt ~= b.hiddenAt then
			return a.hiddenAt > b.hiddenAt
		end
		return a.name:lower() < b.name:lower()
	end)
	return out
end

---@param itemID number
---@param name string|nil
---@return boolean
function Config.HideSellItem(itemID, name)
	return HideIn(SELL_HIDDEN_FIELD, "sell", itemID, name)
end

---@param itemID number
---@return boolean
function Config.UnhideSellItem(itemID)
	return UnhideIn(SELL_HIDDEN_FIELD, "sell", itemID)
end

---@return integer restoredCount
function Config.RestoreAllHiddenSellItems()
	return RestoreAllIn(SELL_HIDDEN_FIELD, "sell")
end

---@param itemID number
---@return boolean
function Config.IsSellItemHidden(itemID)
	return IsHiddenIn(SELL_HIDDEN_FIELD, itemID)
end

---@return table[]
function Config.GetHiddenSellItems()
	return GetHiddenIn(SELL_HIDDEN_FIELD)
end

local function MailHiddenMap()
	local root = HiddenMapOf("mailHiddenItems")
	local key = Agio.Characters.GetCurrentKey() or "__default__"
	if type(root[key]) ~= "table" then
		-- Up to 0.17.0 every character shared the "__default__" list: a character's first list starts as a copy of it, so
		-- nothing hidden before is shown again.
		local shared = root["__default__"]
		local map = {}
		if key ~= "__default__" and type(shared) == "table" then
			for id, entry in pairs(shared) do
				map[id] = entry
			end
		end
		root[key] = map
	end
	return root[key], root
end

---@param itemID number
---@param name string|nil
---@return boolean
function Config.HideMailItem(itemID, name)
	local id = NormalizeItemID(itemID)
	if not id then
		return false
	end
	local map, root = MailHiddenMap()
	local now = (type(_G.time) == "function" and _G.time()) or 0
	map[id] = {
		name = NameToStore(name, id),
		hiddenAt = now,
	}
	Agio.Log("info", "config", "mail.hide", "Item hidden from list", { list = "mail", itemID = id })
	CommitChange("mailHiddenItems", nil, root)
	return true
end

---@param itemID number
---@return boolean
function Config.UnhideMailItem(itemID)
	local id = NormalizeItemID(itemID)
	if not id then
		return false
	end
	local map, root = MailHiddenMap()
	if map[id] == nil then
		return false
	end
	map[id] = nil
	Agio.Log("info", "config", "mail.unhide", "Item unhidden from list", { list = "mail", itemID = id })
	CommitChange("mailHiddenItems", nil, root)
	return true
end

---@param itemID number
---@return boolean
function Config.IsMailItemHidden(itemID)
	local id = NormalizeItemID(itemID)
	if not id then
		return false
	end
	local map = MailHiddenMap()
	return map[id] ~= nil
end

---@return table[]
function Config.GetHiddenMailItems()
	local map = MailHiddenMap()
	local list = {}
	for id, entry in pairs(map) do
		if type(id) == "number" and type(entry) == "table" then
			list[#list + 1] = {
				id = id,
				name = NameToShow(entry.name, id),
				hiddenAt = tonumber(entry.hiddenAt) or 0,
			}
		end
	end
	table.sort(list, function(a, b)
		if a.hiddenAt ~= b.hiddenAt then
			return a.hiddenAt > b.hiddenAt
		end
		return a.id < b.id
	end)
	return list
end

---@param itemID number
---@param name string|nil
---@return boolean
function Config.HideTopSeller(itemID, name)
	return HideIn(TOP_SELLERS_HIDDEN_FIELD, "topSellers", itemID, name)
end

---@param itemID number
---@return boolean
function Config.UnhideTopSeller(itemID)
	return UnhideIn(TOP_SELLERS_HIDDEN_FIELD, "topSellers", itemID)
end

---@return integer restoredCount
function Config.RestoreAllTopSellers()
	return RestoreAllIn(TOP_SELLERS_HIDDEN_FIELD, "topSellers")
end

--- The client's category tree kept for the browse mode (issue #266): state, read and written by BrowseIndex only.
---@return table|nil copy { locale, build, tree } as stored; nil before a house has been open
function Config.GetCategoryCopy()
	return Agio.db and Agio.db.ahCategoryCopy or nil
end

---@param copy table { locale, build, tree } of plain tables
function Config.SetCategoryCopy(copy)
	Config.Set("ahCategoryCopy", copy)
end

---@param itemID number
---@return boolean
function Config.IsTopSellerHidden(itemID)
	return IsHiddenIn(TOP_SELLERS_HIDDEN_FIELD, itemID)
end

---@return table[]
function Config.GetHiddenTopSellers()
	return GetHiddenIn(TOP_SELLERS_HIDDEN_FIELD)
end

--- A hidden-item set of a module: its items by id in one account-wide field (Agio.db[field]), with the scope name its log
--- events carry. The owning module binds it once and declares the field in its own schema (Agio_Deals binds
--- dealsHiddenItems in Core/DealsHidden.lua), so the core names no module. The Auction House lists share these helpers through their own functions.
---@param field string
---@param scope string
---@return { Hide: fun(itemID: number, name: string|nil): boolean, Unhide: fun(itemID: number): boolean, RestoreAll: fun(): integer, IsHidden: fun(itemID: number): boolean, GetHidden: fun(): table[] }
function Config.HiddenItemSet(field, scope)
	return {
		Hide = function(itemID, name)
			return HideIn(field, scope, itemID, name)
		end,
		Unhide = function(itemID)
			return UnhideIn(field, scope, itemID)
		end,
		RestoreAll = function()
			return RestoreAllIn(field, scope)
		end,
		IsHidden = function(itemID)
			return IsHiddenIn(field, itemID)
		end,
		GetHidden = function()
			return GetHiddenIn(field)
		end,
	}
end

-- ============================================================================
-- Exact Auction House Fee / Net Helpers (delegating to Agio.Money)
-- ============================================================================

--- True while the open Auction House is the neutral one (Blackwater). The open house is detected by Core/AHHouse.lua.
---@return boolean
function Agio.IsNeutralAH()
	return Agio.AH ~= nil and Agio.AH.GetOpenHouse ~= nil and Agio.AH.GetOpenHouse() == "neutral"
end

-- The cut percent of a boolean neutral flag: nil (the open house decides) when the flag is not given.
---@param isNeutral boolean|nil
---@return number|nil
local function CutPctOfFlag(isNeutral)
	if isNeutral == nil then
		return nil
	end
	return Agio.Money.CutPctFor(isNeutral and "neutral" or "faction")
end

---@param priceCopper number
---@param isNeutral boolean|nil nil = the house that is open now
---@return number
function Agio.CalcAHFee(priceCopper, isNeutral)
	return Agio.Money.CutAmount(priceCopper, CutPctOfFlag(isNeutral))
end

---@param priceCopper number
---@param isNeutral boolean|nil nil = the house that is open now
---@return number
function Agio.CalcAHNet(priceCopper, isNeutral)
	return Agio.Money.NetAfterCut(priceCopper, CutPctOfFlag(isNeutral))
end
