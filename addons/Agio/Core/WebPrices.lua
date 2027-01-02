local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.WebPrices: receives optional price files downloaded from the website (Agio_WebPrices addon, not shipped in this
-- repository or release ZIP). Agio_WebPrices loads after Agio and calls Agio.WebPrices.Add(tbl) once per house before
-- login. Accepted tables stay unparsed in memory until the player's region and ruleset are resolved, then only matching
-- houses are kept and all others are dropped. Nothing is written to SavedVariables and nothing is decoded until read.

local WebPrices = {}
Agio.WebPrices = WebPrices

local PackedRow = Agio.PackedRow

WebPrices.SCHEMA = "agio.web_prices"
WebPrices.SCHEMA_VERSION = 1

local VALID_REGIONS = { us = true, eu = true, kr = true, tw = true }
local VALID_RULESETS = { normal = true, pvp = true, roleplay = true, roleplay_pvp = true, hardcore = true }
local VALID_FACTIONS = { alliance = true, horde = true, neutral = true }

if Agio.Strings and type(Agio.Strings.Register) == "function" then
	Agio.Strings.Register("web_prices", {
		source_label = {
			es = "Descarga web",
			en = "Web download",
		},
		invalid_file = {
			es = "Un archivo de precios web no es válido y se ignoró.",
			en = "A web price file is invalid and was ignored.",
		},
		newer_version = {
			es = "Un archivo de precios web requiere una versión más nueva de Agio.",
			en = "A web price file requires a newer version of Agio.",
		},
		other_realm = {
			es = "Los archivos de precios web son de otro reino. Descarga los de tu reino en agioah.com.",
			en = "Web price files are for another realm. Download your realm's files at agioah.com.",
		},
	})
end

local pending = {} ---@type table[]
local activeHouses = {} ---@type table<string, table>
local scopeRegion = nil ---@type string|nil
local scopeRuleset = nil ---@type string|nil
local hadValidFile = false

-- Per-session notice/log guards so broken, newer or other-realm files notify once.
local notifiedInvalid = false
local notifiedNewer = false
local notifiedOtherRealm = false
local queuedInvalid = false
local queuedNewer = false

-- Lazy caches per house table (weak keys so replaced/dropped tables are collected).
local colIndexCache = setmetatable({}, { __mode = "k" })
local itemIdsCache = setmetatable({}, { __mode = "k" })
local newestHourCache = setmetatable({}, { __mode = "k" })

local function Text(key, fallback)
	if Agio.Strings and type(Agio.Strings.T) == "function" then
		return Agio.Strings.T("web_prices", key)
	end
	return fallback
end

local function NotifyOnce(kind, key, fallback)
	if not (Agio.Kit and type(Agio.Kit.Notify) == "function") then
		return false
	end
	Agio.Kit.Notify(Text(key, fallback), kind)
	return true
end

local function FlushNotices()
	if queuedNewer and not notifiedNewer then
		if NotifyOnce("warn", "newer_version", "A web price file requires a newer version of Agio.") then
			notifiedNewer = true
			queuedNewer = false
		end
	end
	if queuedInvalid and not notifiedInvalid then
		if NotifyOnce("warn", "invalid_file", "A web price file is invalid and was ignored.") then
			notifiedInvalid = true
			queuedInvalid = false
		end
	end
end

local function LowerString(value)
	if type(value) ~= "string" then
		return nil
	end
	local s = value:lower():match("^%s*(.-)%s*$")
	return (s ~= "") and s or nil
end

---@param tbl any
---@return boolean ok, string|nil reason
local function Validate(tbl)
	if type(tbl) ~= "table" then
		return false, "not_table"
	end
	if tbl.schema ~= WebPrices.SCHEMA then
		return false, "bad_schema"
	end
	if type(tbl.schema_version) ~= "number" or tbl.schema_version % 1 ~= 0 then
		return false, "bad_version"
	end
	if tbl.schema_version > WebPrices.SCHEMA_VERSION then
		return false, "newer_version"
	end
	if tbl.schema_version ~= WebPrices.SCHEMA_VERSION then
		return false, "bad_version"
	end
	local region = LowerString(tbl.region)
	local ruleset = LowerString(tbl.ruleset)
	local faction = LowerString(tbl.faction)
	if not (region and VALID_REGIONS[region]) then
		return false, "bad_region"
	end
	if not (ruleset and VALID_RULESETS[ruleset]) then
		return false, "bad_ruleset"
	end
	if not (faction and VALID_FACTIONS[faction]) then
		return false, "bad_faction"
	end
	if type(tbl.as_of_hour) ~= "number" or tbl.as_of_hour <= 0 then
		return false, "bad_as_of_hour"
	end
	if type(tbl.columns) ~= "table" or #tbl.columns == 0 then
		return false, "bad_columns"
	end
	if type(tbl.items) ~= "table" then
		return false, "bad_items"
	end
	if tbl.history ~= nil and type(tbl.history) ~= "table" then
		return false, "bad_history"
	end
	return true, nil
end

-- The houses in use changed: the market provider chooses the source of each house again.
local function EmitChange()
	Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "web" })
end

local function MatchesScope(tbl, region, ruleset)
	return LowerString(tbl.region) == region and LowerString(tbl.ruleset) == ruleset
end

local function ColumnIndex(tbl)
	local idx = colIndexCache[tbl]
	if idx then
		return idx
	end
	idx = {}
	local cols = tbl.columns
	for i = 1, #cols do
		idx[cols[i]] = i
	end
	colIndexCache[tbl] = idx
	return idx
end

--- Registers one website price table (called by Agio_WebPrices before login).
--- Validates schema and types without decoding rows or copying into SavedVariables.
---@param tbl any
---@return boolean accepted
function WebPrices.Add(tbl)
	local ok, reason = Validate(tbl)
	if not ok then
		if reason == "newer_version" then
			if not notifiedNewer then
				Agio.Log("warn", "web_prices", "version.newer", "Web price file requires a newer version of Agio", {
					schemaVersion = type(tbl) == "table" and tbl.schema_version or nil,
					supported = WebPrices.SCHEMA_VERSION,
				})
				queuedNewer = true
				FlushNotices()
			end
			return false
		end
		if not notifiedInvalid then
			Agio.Log("warn", "web_prices", "invalid", "Invalid web price file ignored", {
				reason = reason,
			})
			queuedInvalid = true
			FlushNotices()
		end
		return false
	end

	hadValidFile = true
	local faction = LowerString(tbl.faction)
	if scopeRegion and scopeRuleset then
		if MatchesScope(tbl, scopeRegion, scopeRuleset) and faction then
			activeHouses[faction] = tbl
			EmitChange()
		end
	else
		pending[#pending + 1] = tbl
	end
	return true
end

--- Filters pending and stored houses to the player's region and ruleset, dropping all others.
--- Shows one short notice per session naming agioah.com when valid files exist but none match.
---@param region string|nil
---@param ruleset string|nil
function WebPrices.ApplyScope(region, ruleset)
	local r = LowerString(region)
	local s = LowerString(ruleset)
	if not r or not s then
		return
	end
	scopeRegion = r
	scopeRuleset = s

	local nextActive = {}
	for i = 1, #pending do
		local tbl = pending[i]
		if MatchesScope(tbl, r, s) then
			local faction = LowerString(tbl.faction)
			if faction then
				nextActive[faction] = tbl
			end
		end
	end
	for faction, tbl in pairs(activeHouses) do
		if MatchesScope(tbl, r, s) and nextActive[faction] == nil then
			nextActive[faction] = tbl
		end
	end
	pending = {}
	local changed = false
	for faction in pairs(VALID_FACTIONS) do
		changed = changed or activeHouses[faction] ~= nextActive[faction]
	end
	activeHouses = nextActive
	if changed then
		EmitChange()
	end

	FlushNotices()
	if hadValidFile and next(activeHouses) == nil and not notifiedOtherRealm then
		Agio.Log("info", "web_prices", "other_realm", "Web price files are for another realm; all ignored", {
			region = r,
			ruleset = s,
		})
		if NotifyOnce("info", "other_realm", "Web price files are for another realm. Download your realm's files at agioah.com.") then
			notifiedOtherRealm = true
		end
	end
end

--- Returns the active raw house table for `faction` ("alliance" | "horde" | "neutral"), or nil.
---@param faction string|nil
---@return table|nil
function WebPrices.GetHouse(faction)
	local f = LowerString(faction)
	return f and activeHouses[f] or nil
end

--- True when the active house for `faction` has loaded web price data.
---@param faction string|nil
---@return boolean
function WebPrices.HasHouse(faction)
	return WebPrices.GetHouse(faction) ~= nil
end

--- True when at least one active web house is loaded for the player's scope.
---@return boolean
function WebPrices.HasAnyHouse()
	return next(activeHouses) ~= nil
end

--- Reads and lazily decodes one item row from `faction`'s web house table.
---@param faction string|nil
---@param itemKey string|number|table
---@param exact boolean|nil  when true, a variant without its own row returns nil instead of the plain item
---@return table|nil
function WebPrices.ReadItem(faction, itemKey, exact)
	local tbl = WebPrices.GetHouse(faction)
	if not tbl then
		return nil
	end
	local items = tbl.items
	local idStr, suffixStr
	if type(itemKey) == "string" then
		idStr, suffixStr = itemKey:match("^i:(%d+):(%-?%d+)")
		if not idStr then
			idStr = itemKey:match("^i:(%d+)")
		end
	elseif type(itemKey) == "number" and itemKey > 0 then
		idStr = tostring(math.floor(itemKey))
	end
	if not idStr then
		return nil
	end
	local raw = nil
	local suffix = tonumber(suffixStr)
	if suffix and suffix ~= 0 then
		raw = items[idStr .. ":" .. tostring(math.floor(suffix))]
		if exact == true then
			if raw == nil then
				return nil
			end
		else
			raw = raw or items[tonumber(idStr)] or items[idStr]
		end
	else
		raw = items[tonumber(idStr)] or items[idStr]
	end
	if raw == nil then
		return nil
	end
	local row = PackedRow.Cached(raw, #tbl.columns)
	if type(row) ~= "table" then
		return nil
	end
	local idx = ColumnIndex(tbl)
	local noVal = tonumber(tbl.no_value) or 0
	local function Positive(colName)
		local pos = idx[colName]
		local v = pos and tonumber(row[pos]) or nil
		if v and v > noVal then
			return v
		end
		return nil
	end
	local asOfHour = Positive("asOfHour") or tbl.as_of_hour
	local asOfDay = Positive("asOfDay") or (asOfHour and math.floor(asOfHour / 24)) or nil
	return {
		lowest = Positive("lowest"),
		typical = Positive("typical") or Positive("recent"),
		recent = Positive("recent"),
		longTerm = Positive("longTerm"),
		listings = Positive("listings"),
		salesPerDay = Positive("salesPerDay"),
		asOfHour = asOfHour,
		asOfDay = asOfDay,
		source = "web_prices",
		fromWeb = true,
	}
end

--- Reads only the salesPerDay field of one item id from `faction`'s web house table without populating PackedRow.Cached.
---@param faction string|nil
---@param itemId integer|string
---@return number|nil
function WebPrices.ReadSalesPerDay(faction, itemId)
	local tbl = WebPrices.GetHouse(faction)
	if not tbl then
		return nil
	end
	local pos = ColumnIndex(tbl).salesPerDay
	if not pos then
		return nil
	end
	local items = tbl.items
	local raw = items[itemId] or items[tostring(itemId)]
	if raw == nil then
		return nil
	end
	local v = tonumber(PackedRow.Field(raw, pos))
	local noVal = tonumber(tbl.no_value) or 0
	if v and v > noVal then
		return v
	end
	return nil
end

--- Sorted, deduplicated positive integer item IDs of `faction`'s web house (cached lazily).
---@param faction string|nil
---@return integer[]
function WebPrices.GetItemIds(faction)
	local tbl = WebPrices.GetHouse(faction)
	if not tbl then
		return {}
	end
	local cached = itemIdsCache[tbl]
	if cached then
		return cached
	end
	local seen, ids = {}, {}
	for rawKey in pairs(tbl.items) do
		local id = tonumber(rawKey)
		if id and id > 0 and id % 1 == 0 and not seen[id] then
			seen[id] = true
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	itemIdsCache[tbl] = ids
	return ids
end

--- Returns the UTC hour key of `faction`'s web house (newest row `asOfHour` if present, else `tbl.as_of_hour`).
---@param faction string|nil
---@return number|nil
function WebPrices.GetAsOfHour(faction)
	local tbl = WebPrices.GetHouse(faction)
	if not tbl then
		return nil
	end
	local cached = newestHourCache[tbl]
	if cached ~= nil then
		return cached or nil
	end
	local idx = ColumnIndex(tbl)
	local pos = idx.asOfHour
	local newest = tbl.as_of_hour
	if pos then
		for _, row in pairs(tbl.items) do
			local v = tonumber(PackedRow.Field(row, pos))
			if v and v > 0 and (not newest or v > newest) then
				newest = v
			end
		end
	end
	newestHourCache[tbl] = newest or false
	return newest
end

--- Returns the UTC day key of `faction`'s web house, derived from `GetAsOfHour`.
---@param faction string|nil
---@return number|nil
function WebPrices.GetAsOfDay(faction)
	local hour = WebPrices.GetAsOfHour(faction)
	if not hour then
		return nil
	end
	return math.floor(hour / 24)
end

--- Returns the raw packed history string of one item ID in `faction`'s web house, or nil.
---@param faction string|nil
---@param itemId number|nil
---@return string|nil
function WebPrices.GetHistoryRaw(faction, itemId)
	local tbl = WebPrices.GetHouse(faction)
	if not tbl or type(tbl.history) ~= "table" or not itemId then
		return nil
	end
	local packed = tbl.history[itemId]
	return type(packed) == "string" and packed or nil
end

--- True when `faction`'s web house contains at least one history entry.
---@param faction string|nil
---@return boolean
function WebPrices.HasHistory(faction)
	local tbl = WebPrices.GetHouse(faction)
	return tbl ~= nil and type(tbl.history) == "table" and next(tbl.history) ~= nil
end

--- Localized source label for web download prices.
---@return string
function WebPrices.SourceLabel()
	return Text("source_label", "Web download")
end

--- Offline tests only: clears all pending/active houses and notice guards.
function WebPrices.ResetForTests()
	pending = {}
	activeHouses = {}
	scopeRegion = nil
	scopeRuleset = nil
	hadValidFile = false
	notifiedInvalid = false
	notifiedNewer = false
	notifiedOtherRealm = false
	queuedInvalid = false
	queuedNewer = false
	colIndexCache = setmetatable({}, { __mode = "k" })
	itemIdsCache = setmetatable({}, { __mode = "k" })
	newestHourCache = setmetatable({}, { __mode = "k" })
end

return WebPrices
