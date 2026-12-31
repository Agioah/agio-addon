local _, ns = ...
local Agio = _G.Agio or {}
_G.Agio = Agio

-- Agio.MarketProvider: the price source of Agio. It reads only the Agio Sync pricebook that the Agio Sync app
-- writes into the addon folders: pricebook_active.lua, pricebook_status.lua and pricebook_extras.lua (Agio_Prices),
-- pricebook_history.lua (Agio_History) and pricebook_houses.lua (Agio_Houses). Each table is read from the registry
-- (Agio.Pricebook, Core/Pricebook.lua); the core namespace field is the fallback for the offline tests. Nothing else is a
-- price source. The item rows and the house rows are either tables or packed strings (Core/PackedRow.lua): every row is
-- read through Agio.PackedRow, by its type, so both forms of an Agio Sync table read the same.
local Bridge = {}
Agio.MarketProvider = Bridge
local PackedRow = Agio.PackedRow

-- Series of the local price history: one realm scope and one region scope of the logged-in character. Set by RefreshScopes.
local active = {}        -- { realm, region, faction, realmName, portal, ruleset, rulesetSource, realmReason, regionReason }
local scopesDirty = true
local warnedUnresolved = false
local allKeysCache = nil
local dataVersion = 0    -- bumped with every refresh of the active scopes (see GetDataVersion)
-- Caches derived from the loaded pricebook table; keyed by that table, so a new ns.PricebookData is read at once.
local pricebookCache = { pb = nil, cols = nil, count = nil }

local function NormalizeKey(k)
	return Agio.ItemKey and Agio.ItemKey.Normalize(k) or nil
end

-- Case, accent and space folding for scope names, through the core's identity folding.
---@param value any
---@return string|nil
local function Fold(value)
	local folded = Agio.Characters and Agio.Characters.FoldIdentity and Agio.Characters.FoldIdentity(value) or nil
	return folded and (folded:gsub("%s+", "")) or nil
end

-- Lower case, trimmed, with the spaces inside a word turned into hyphens ('Hardcore Horde' -> 'hardcore-horde').
---@param value string
---@return string
local function Slug(value)
	local s = value:lower():gsub("^%s+", ""):gsub("%s+$", "")
	return (s:gsub("%s+", "-"))
end

-- Faction and realm of the logged-in character, read from the core's character registry.
---@return table { faction, realm, ruleset }
local function ReadIdentity()
	local characters = Agio.Characters
	if not characters or type(characters.GetCurrent) ~= "function" then
		return {}
	end
	local me = characters.GetCurrent()
	return {
		faction = me.faction,
		realm = me.realm,
		ruleset = characters.RulesetOf and characters.RulesetOf(me.realm) or nil,
	}
end

-- The rulesets of Forever, by lower-case name, with their written form. A realm name that names none of them gives none.
local KNOWN_RULESETS = {
	["hardcore"] = "Hardcore",
	["roleplay pvp"] = "Roleplay PvP",
	["roleplay"] = "Roleplay",
	["pvp"] = "PvP",
	["normal"] = "Normal",
}

-- The ruleset codes of the Agio Sync app (its ruleset table): the lower-case name of the ruleset,
-- with a space inside the name turned into '_' ('Roleplay PvP' -> 'roleplay_pvp'). The price series and the history
-- header use these codes, so the addon and the app name the same series.
local RULESET_CODES = {
	["normal"] = "normal",
	["pvp"] = "pvp",
	["roleplay"] = "roleplay",
	["roleplay pvp"] = "roleplay_pvp",
	["hardcore"] = "hardcore",
}

---@param ruleset string|nil  a ruleset name ('Roleplay PvP') or code
---@return string|nil code  the app's code, nil for a name Forever does not have
local function RulesetCode(ruleset)
	if type(ruleset) ~= "string" then
		return nil
	end
	return RULESET_CODES[ruleset:lower():match("^%s*(.-)%s*$")]
end

local RULESET_NAMES = {
	normal = "Normal",
	pvp = "PvP",
	roleplay = "Roleplay",
	roleplay_pvp = "Roleplay PvP",
	hardcore = "Hardcore",
}

-- The ruleset from the game rules: Hardcore, Roleplay PvP, Roleplay, PvP or Normal. Returns nil and a reason when the
-- rules API is missing or a value is not a boolean.
---@return string|nil ruleset, string|nil reason
local function ReadRulesetFromGameRules()
	if Agio.Characters and type(Agio.Characters.ReadGameRuleset) == "function" then
		local code, reason = Agio.Characters.ReadGameRuleset()
		return code and RULESET_NAMES[code] or nil, reason
	end
	return nil, "rules_unavailable"
end

-- Ruleset of the logged-in character. The game rules come first; only when C_GameRules is unavailable is the
-- ruleset read from the realm name. Returns nil and a reason when neither is certain.
---@param identity table
---@return string|nil ruleset, string|nil source, string|nil reason
local function ReadRuleset(identity)
	if not identity.faction and not identity.realm then
		return nil, nil, "identity_pending"
	end
	local ruleset, reason = ReadRulesetFromGameRules()
	if ruleset then
		return ruleset, "game_rules", nil
	end
	if reason == "rules_unavailable" then
		local known = identity.ruleset and KNOWN_RULESETS[identity.ruleset:lower()] or nil
		if known then
			return known, "realm_name", nil
		end
		return nil, "realm_name", "ruleset_unknown"
	end
	return nil, "game_rules", reason
end

-- The client's portal ("US", "EU", "KR", "TW"), upper-cased, read through the "Portal" CVar. nil when the client does
-- not report it.
---@return string|nil
local function ReadPortal()
	local getCVar = _G.GetCVar
	if type(getCVar) ~= "function" and _G.C_CVar and type(_G.C_CVar.GetCVar) == "function" then
		getCVar = _G.C_CVar.GetCVar
	end
	if type(getCVar) ~= "function" then
		return nil
	end
	local ok, value = Agio.SafeCall("provider", "read.portal", getCVar, "Portal")
	if not ok or type(value) ~= "string" then
		return nil
	end
	local portal = value:match("^%s*(%a+)%s*$")
	return portal and portal:upper() or nil
end

-- Realm scope '<Ruleset>-<Faction>' of the character. nil with the reason when faction or ruleset is not certain.
---@param faction string|nil
---@param ruleset string|nil
---@param rulesetReason string|nil
---@return string|nil scope, string|nil reason
local function ResolveRealm(faction, ruleset, rulesetReason)
	if rulesetReason == "identity_pending" then
		return nil, "identity_pending"
	end
	if not faction then
		return nil, "faction_unknown"
	end
	if not ruleset then
		return nil, rulesetReason or "ruleset_unknown"
	end
	return ruleset .. "-" .. faction, nil
end

-- Region scope 'Forever-<PORTAL>', or 'Forever-HC-<PORTAL>' on Hardcore. nil with the reason when the portal or the
-- ruleset (Hardcore or not) is not known.
---@param portal string|nil
---@param hardcore boolean|nil
---@param rulesetReason string|nil
---@return string|nil scope, string|nil reason
local function ResolveRegion(portal, hardcore, rulesetReason)
	if hardcore == nil then
		return nil, rulesetReason or "ruleset_unknown"
	end
	if not portal then
		return nil, "portal_unknown"
	end
	return (hardcore and "Forever-HC-" or "Forever-") .. portal, nil
end

local warnedActiveScope = false
local warnedHousesScope = false
local warnedHistoryScope = false
local REALMS_ADDON = "Agio_Realms"
local realmsLoadAttempted = false
local realmSlot = nil
local realmBook = nil
local realmBookScope = nil
local realmHouseCache = { house = nil, cols = nil, count = nil }
local selectingRealm = false
local UpdateRealmSelection

-- Cached scope decisions keyed by table identity, scope function identity and scopeCacheVersion.
-- Cleared whenever scopes refresh, a pricebook table is published, or tests reset.
local scopeCacheVersion = 0
local activeCheck = { pb = nil, fn = nil, seriesFn = nil, version = -1, result = nil }
local housesCheck = { book = nil, fn = nil, version = -1, result = nil }
local otherRealmCheck = { activePb = nil, housesBook = nil, scope = nil, version = -1, result = false }
local realmBookCheck = { fn = nil, version = -1, result = nil }

--- Drops all cached scope decisions so the next read checks the current tables and scope.
local function InvalidateScopeCache()
	scopeCacheVersion = scopeCacheVersion + 1
	activeCheck.version = -1
	housesCheck.version = -1
	otherRealmCheck.version = -1
	realmBookCheck.version = -1
end

--- Returns the region.ruleset code of an active pricebook header (for example "us.normal"), or nil.
---@param pb table|nil
---@return string|nil
local function ActivePricebookScope(pb)
	if type(pb) ~= "table" or type(pb.series) ~= "table" then
		return nil
	end
	local s = pb.series
	if type(s.region) ~= "string" or type(s.ruleset) ~= "string" then
		return nil
	end
	local code = RulesetCode(s.ruleset)
	if not code then
		return nil
	end
	return Slug(s.region) .. "." .. code
end

--- Returns the region.ruleset code of a houses or realm-slot book, or nil when empty or missing headers.
---@param book table|nil
---@return string|nil
local function HousesBookScope(book)
	if type(book) ~= "table" or type(book.houses) ~= "table" or next(book.houses) == nil then
		return nil
	end
	if type(book.region) ~= "string" or type(book.ruleset) ~= "string" then
		return nil
	end
	return Slug(book.region) .. "." .. Slug(book.ruleset)
end

--- Returns the active region.ruleset code, falling back to the prefix of GetActiveSeriesId for offline tests.
---@return string|nil
local function ActiveScopeCode()
	local scope = Bridge.GetActiveRegionRuleset()
	if scope then
		return scope
	end
	if type(Bridge.GetActiveSeriesId) == "function" then
		local series = Bridge.GetActiveSeriesId()
		if type(series) == "string" then
			return series:match("^([^%.]+%.[^%.]+)%.")
		end
	end
	return nil
end

-- Recomputes the active realm and region scopes. Called lazily after a change of the identity or the portal, on login
-- (Agio.OnReady) and by Bridge.RefreshScopes.
local function RefreshScopes()
	scopesDirty = false
	dataVersion = dataVersion + 1
	InvalidateScopeCache()
	local identity = ReadIdentity()
	local portal = ReadPortal()
	local ruleset, rulesetSource, rulesetReason = ReadRuleset(identity)
	local hardcore = nil
	if ruleset then
		hardcore = Fold(ruleset) == "hardcore"
	end
	local realm, realmReason = ResolveRealm(identity.faction, ruleset, rulesetReason)
	local region, regionReason = ResolveRegion(portal, hardcore, rulesetReason)
	active = {
		realm = realm,
		region = region,
		faction = identity.faction,
		realmName = identity.realm,
		portal = portal,
		ruleset = ruleset,
		rulesetSource = rulesetSource,
		realmReason = realmReason,
		regionReason = regionReason,
	}
	if Agio.WebPrices and type(Agio.WebPrices.ApplyScope) == "function" then
		local rulesetCode = RulesetCode(ruleset)
		local regionCode = nil
		if type(region) == "string" then
			regionCode = region:match("^Forever%-HC%-(%u%u)$") or region:match("^Forever%-(%u%u)$")
		end
		if rulesetCode and regionCode then
			Agio.WebPrices.ApplyScope(Slug(regionCode), rulesetCode)
		end
	end
	if UpdateRealmSelection then
		UpdateRealmSelection("scope_resolved")
	end
	Agio.Log("debug", "provider", "scope.resolved", "Active scopes resolved", {
		realmKnown = realm ~= nil,
		region = region or "none",
		ruleset = ruleset or "none",
		rulesetSource = rulesetSource or "none",
		realmReason = realmReason,
		regionReason = regionReason,
		faction = identity.faction,
		portal = portal,
	})
	if (not realm or not region) and realmReason ~= "identity_pending" and not warnedUnresolved then
		warnedUnresolved = true
		Agio.Log("warn", "provider", "scope.unresolved", "Active price scope cannot be determined; pricebook values stay nil", {
			realmReason = realmReason,
			regionReason = regionReason,
			ruleset = ruleset or "none",
			rulesetSource = rulesetSource or "none",
			faction = identity.faction,
			portal = portal,
		})
	end
end

local function EnsureScopes()
	if scopesDirty then
		RefreshScopes()
	end
end

-- ---------------------------------------------------------------------------
-- Agio Sync pricebook (pricebook_active.lua, pricebook_status.lua, pricebook_history.lua)
-- ---------------------------------------------------------------------------

-- The addon namespace field of each Agio Sync table: the fallback when the registry has no table of that kind.
local PUBLISHED_FIELD = {
	active = "PricebookData",
	status = "PricebookClientStatus",
	extras = "PricebookExtras",
	history = "PricebookHistory",
	houses = "PricebookHouses",
	realms = "PricebookRealms",
}

--- The Agio Sync table of one kind: the registry's, published by its addon, else the core namespace field (the offline
--- tests inject the tables there). nil while neither has it.
---@param kind string  "active" | "status" | "extras" | "history" | "houses" | "realms"
---@return table|nil
local function Published(kind)
	local registry = Agio.Pricebook
	local tbl = registry and registry.Get(kind) or nil
	if type(tbl) == "table" then
		return tbl
	end
	local field = ns and PUBLISHED_FIELD[kind]
	local fallback = type(ns) == "table" and field and ns[field] or nil
	if type(fallback) == "table" then
		return fallback
	end
	return nil
end

---@return number  milliseconds of the client's profiler clock (0 when the client has none)
local function ProfileMs()
	if type(_G.debugprofilestop) == "function" then
		return _G.debugprofilestop()
	end
	return 0
end

--- True when a published active or houses file belongs to a different realm than `scope`. Cached per table identity.
---@param scope string
---@return boolean
local function CurrentFilesAreOtherRealm(scope)
	local activePb = Published("active")
	local housesBook = Published("houses")
	if otherRealmCheck.version == scopeCacheVersion and otherRealmCheck.scope == scope
		and otherRealmCheck.activePb == activePb and otherRealmCheck.housesBook == housesBook then
		return otherRealmCheck.result
	end
	local result = false
	local activeScope = ActivePricebookScope(activePb)
	if activeScope and activeScope ~= scope then
		result = true
	else
		local housesScope = HousesBookScope(housesBook)
		if housesScope and housesScope ~= scope then
			result = true
		end
	end
	otherRealmCheck.activePb = activePb
	otherRealmCheck.housesBook = housesBook
	otherRealmCheck.scope = scope
	otherRealmCheck.version = scopeCacheVersion
	otherRealmCheck.result = result
	return result
end

--- Drops caches derived from the selected realm slot and bumps dataVersion.
local function ClearRealmDerivedCaches()
	allKeysCache = nil
	bisCache = nil
	realmHouseCache = { house = nil, cols = nil, count = nil }
	dataVersion = dataVersion + 1
	InvalidateScopeCache()
end

--- Keeps the realm slot matching `scope` and frees every other slot in the published table.
---@param scope string
---@return any slot, table|nil book
local function SelectRealmSlot(scope)
	local raw = Published("realms")
	if type(raw) ~= "table" then
		return nil, nil
	end
	local matchedSlot, matchedBook = nil, nil
	for slot, book in pairs(raw) do
		if HousesBookScope(book) == scope then
			matchedSlot, matchedBook = slot, book
			break
		end
	end
	for slot in pairs(raw) do
		if slot ~= matchedSlot then
			raw[slot] = nil
		end
	end
	realmSlot = matchedSlot
	realmBook = matchedBook
	realmBookScope = matchedBook and scope or nil
	ClearRealmDerivedCaches()
	return matchedSlot, matchedBook
end

--- Loads Agio_Realms once per session when the character's realm is known and the current-realm files belong to another realm.
---@param reason string
---@return table|nil
local function EnsureRealms(reason)
	local scope = Bridge.GetActiveRegionRuleset()
	if not scope or not CurrentFilesAreOtherRealm(scope) then
		return nil
	end
	if realmBook and realmBookScope == scope then
		return realmBook
	end
	if selectingRealm then
		return nil
	end
	selectingRealm = true
	if Published("realms") ~= nil then
		local slot, book = SelectRealmSlot(scope)
		selectingRealm = false
		if book then
			Agio.Log("info", "pricebook", "realms.load", "Other realm prices selected from published slots", {
				addon = REALMS_ADDON,
				reason = reason,
				slot = slot,
				region = book.region,
				ruleset = book.ruleset,
			})
		end
		return book
	end
	if realmsLoadAttempted then
		selectingRealm = false
		return nil
	end
	realmsLoadAttempted = true
	local addons = Agio.AddonsAdapter
	if not addons or type(addons.Load) ~= "function" then
		selectingRealm = false
		Agio.Log("warn", "pricebook", "realms.load.failed", "The addon list is missing: other realm prices stay off", {
			addon = REALMS_ADDON,
			reason = reason,
			activeScope = scope,
		})
		return nil
	end
	local started = ProfileMs()
	local loaded = addons.Load(REALMS_ADDON)
	local ms = math.floor(ProfileMs() - started + 0.5)
	if not loaded then
		selectingRealm = false
		Agio.Log("warn", "pricebook", "realms.load.failed", "Other realm prices did not load: they stay off until a reload", {
			addon = REALMS_ADDON,
			reason = reason,
			loaded = false,
			activeScope = scope,
		}, ms)
		return nil
	end
	local slot, book = SelectRealmSlot(scope)
	selectingRealm = false
	if book then
		Agio.Log("info", "pricebook", "realms.load", "Other realm prices loaded on demand", {
			addon = REALMS_ADDON,
			reason = reason,
			slot = slot,
			region = book.region,
			ruleset = book.ruleset,
		}, ms)
		return book
	end
	Agio.Log("info", "pricebook", "realms.no_match", "No realm slot matches the active region and ruleset", {
		addon = REALMS_ADDON,
		reason = reason,
		activeScope = scope,
	}, ms)
	return nil
end

--- Re-evaluates realm slot selection when the character's scope is resolved or changes.
UpdateRealmSelection = function(reason)
	local scope = Bridge.GetActiveRegionRuleset()
	if realmBook and realmBookScope ~= scope then
		realmSlot = nil
		realmBook = nil
		realmBookScope = nil
		ClearRealmDerivedCaches()
	end
	if scope and CurrentFilesAreOtherRealm(scope) then
		EnsureRealms(reason)
	end
end

--- Returns the selected realm slot book matching the active scope, loading Agio_Realms on demand if needed.
---@param reason string|nil
---@return table|nil
local function ActiveRealmBook(reason)
	local scopeFn = Bridge.GetActiveRegionRuleset
	if realmBookCheck.version == scopeCacheVersion and realmBookCheck.fn == scopeFn then
		return realmBookCheck.result
	end
	local scope = scopeFn()
	local result = nil
	if scope then
		if realmBook and realmBookScope == scope then
			result = realmBook
		elseif CurrentFilesAreOtherRealm(scope) then
			result = EnsureRealms(reason or "prices")
		end
	end
	realmBookCheck.fn = scopeFn
	realmBookCheck.version = scopeCacheVersion
	realmBookCheck.result = result
	return result
end

--- Returns the selected realm book and the block of the character's own faction, or nil.
---@param reason string|nil
---@return table|nil book, table|nil house
local function RealmOwnHouseBlock(reason)
	local book = ActiveRealmBook(reason)
	if not book then
		return nil, nil
	end
	EnsureScopes()
	local faction = active.faction and Slug(active.faction) or nil
	if not faction then
		return book, nil
	end
	local house = book.houses[faction]
	if type(house) ~= "table" or type(house.data) ~= "table" then
		return book, nil
	end
	return book, house
end

--- Returns the column index map for a realm slot house block, cached per house table.
---@param house table|nil
---@return table<string, integer>|nil
local function GetRealmHouseColumns(house)
	if realmHouseCache.house == house and realmHouseCache.cols then
		return realmHouseCache.cols
	end
	local cols = house and house.columns
	if type(cols) ~= "table" then
		return nil
	end
	local idx = {}
	for i = 1, #cols do
		idx[cols[i]] = i
	end
	realmHouseCache = { house = house, cols = idx, count = nil }
	return idx
end

--- Returns the row count of a realm slot house block, cached per house table.
---@param house table|nil
---@return integer
local function CountRealmHouseItems(house)
	if realmHouseCache.house == house and realmHouseCache.count ~= nil then
		return realmHouseCache.count
	end
	local data = house and house.data
	local n = 0
	if type(data) == "table" then
		for _ in pairs(data) do
			n = n + 1
		end
	end
	realmHouseCache = { house = house, cols = realmHouseCache.house == house and realmHouseCache.cols or nil, count = n }
	return n
end

--- Returns the active pricebook when it belongs to the active region and ruleset, else nil.
--- Cached by table identity and scopeCacheVersion so item reads do no string work.
---@return table|nil
local function GetPricebookData()
	local pb = Published("active")
	if type(pb) ~= "table" then
		return nil
	end
	local scopeFn = Bridge.GetActiveRegionRuleset
	local seriesFn = Bridge.GetActiveSeriesId
	if activeCheck.pb == pb and activeCheck.version == scopeCacheVersion
		and activeCheck.fn == scopeFn and activeCheck.seriesFn == seriesFn then
		return activeCheck.result
	end
	---@type table|nil
	local result = pb
	local fileScope = ActivePricebookScope(pb)
	if fileScope then
		local scope = ActiveScopeCode()
		if not scope then
			result = nil
		elseif fileScope ~= scope then
			if not warnedActiveScope then
				warnedActiveScope = true
				Agio.Log("warn", "provider", "active.scope", "Active pricebook is of another region or ruleset: not read", {
					fileScope = fileScope,
					activeScope = scope,
				})
			end
			result = nil
		end
	end
	activeCheck.pb = pb
	activeCheck.fn = scopeFn
	activeCheck.seriesFn = seriesFn
	activeCheck.version = scopeCacheVersion
	activeCheck.result = result
	return result
end

-- Column name -> position, from items.columns of the pricebook (schema 2: lowest, typical, longTerm, salesPerDay,
-- listings, asOfDay, recent). Read once per loaded pricebook.
local function GetPricebookColumns(pb)
	if pricebookCache.pb == pb and pricebookCache.cols then
		return pricebookCache.cols
	end
	local cols = pb and pb.items and pb.items.columns
	if type(cols) ~= "table" then
		return nil
	end
	local idx = {}
	for i = 1, #cols do
		idx[cols[i]] = i
	end
	pricebookCache = { pb = pb, cols = idx, count = nil }
	return idx
end

-- Days since 1970-01-01 (UTC) of a "YYYY-MM-DD" text: the day key of the pricebook. nil for any other text.
---@param text any
---@return number|nil
local function DayKeyOfIso(text)
	if type(text) ~= "string" then
		return nil
	end
	local y, m, d = text:match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
	if not y then
		return nil
	end
	y, m, d = tonumber(y), tonumber(m), tonumber(d)
	if m < 1 or m > 12 or d < 1 or d > 31 then
		return nil
	end
	-- Civil date to day count, proleptic Gregorian calendar, the year starting in March.
	if m <= 2 then
		y = y - 1
	end
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local mp = (m + 9) % 12
	local doy = math.floor((153 * mp + 2) / 5) + d - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

--- Converts one packed or table row into the pricebook item figures shape.
---@param rawRow any
---@param colCount integer
---@param idx table<string, integer>
---@param noVal number
---@param asOfDate any
---@return table|nil
local function RowFigures(rawRow, colCount, idx, noVal, asOfDate)
	local row = PackedRow.Cached(rawRow, colCount)
	if type(row) ~= "table" then
		return nil
	end
	local function positive(colName)
		local pos = idx[colName]
		local v = pos and tonumber(row[pos]) or nil
		if v and v > noVal then
			return v
		end
		return nil
	end
	return {
		lowest = positive("lowest"),
		typical = positive("typical") or positive("recent"),
		recent = positive("recent"),
		longTerm = positive("longTerm"),
		listings = positive("listings"),
		salesPerDay = positive("salesPerDay"),
		-- The row's dates: asOfHour (UTC hour key, the exact time of the row) and asOfDay (its UTC day key, else the
		-- pricebook's as_of_date). Nil when the pricebook gives neither.
		asOfHour = positive("asOfHour"),
		asOfDay = positive("asOfDay") or DayKeyOfIso(asOfDate),
	}
end

-- The pricebook row of an item key ("i:<id>" or "i:<id>:<suffix>"): the values of the columns it has, nil for a column
-- without a value. A random-enchant suffix reads its own "<id>:<suffix>" row first and falls back to the item's blended
-- "<id>" row, so an older pricebook without suffix rows keeps working.
---@param itemKey string
---@return table|nil
local function ReadPricebookItem(itemKey)
	local pb = GetPricebookData()
	if pb then
		local data = pb.items and pb.items.data
		if type(data) ~= "table" then
			return nil
		end
		local idStr, suffixStr
		if type(itemKey) == "string" then
			idStr, suffixStr = itemKey:match("^i:(%d+):(%d+)")
			if not idStr then
				idStr = itemKey:match("^i:(%d+)")
			end
		end
		if not idStr then
			return nil
		end
		local row
		local suffix = tonumber(suffixStr)
		if suffix and suffix > 0 then
			row = data[idStr .. ":" .. tostring(math.floor(suffix))]
		end
		row = row or data[tonumber(idStr)] or data[idStr]
		local idx = GetPricebookColumns(pb)
		if not idx then
			return nil
		end
		return RowFigures(row, #pb.items.columns, idx, tonumber(pb.no_value) or 0, pb.as_of_date)
	end
	local book, house = RealmOwnHouseBlock("prices")
	if not book or not house then
		return nil
	end
	local id = Agio.ItemKey and Agio.ItemKey.ToID(itemKey) or nil
	if not id then
		return nil
	end
	local idx = GetRealmHouseColumns(house)
	if not idx then
		return nil
	end
	return RowFigures(house.data[id] or house.data[tostring(id)], #house.columns, idx, tonumber(book.no_value) or 0, house.as_of_date)
end

local function CountPricebookItems(pb)
	if pricebookCache.pb == pb and pricebookCache.count ~= nil then
		return pricebookCache.count
	end
	local data = pb and pb.items and pb.items.data
	local n = 0
	if type(data) == "table" then
		for _ in pairs(data) do
			n = n + 1
		end
	end
	pricebookCache = { pb = pb, cols = pricebookCache.pb == pb and pricebookCache.cols or nil, count = n }
	return n
end

---@return table|nil
function Bridge.GetClientStatus()
	return Published("status")
end

--- True when the loaded Agio Sync pricebook has at least one item row.
---@return boolean
function Bridge.HasActivePricebook()
	local pb = GetPricebookData()
	if pb ~= nil and CountPricebookItems(pb) > 0 then
		return true
	end
	local _, house = RealmOwnHouseBlock("has_active")
	return house ~= nil and CountRealmHouseItems(house) > 0
end

--- Reads an extra dataset published by Agio Sync in pricebook_extras.lua (`ns.PricebookExtras.datasets[key]`)
--- whether or not the app runs now. Returns nil when Agio Sync never wrote it.
---@param key string
---@return table|nil
function Bridge.GetExtraDataset(key)
	if type(key) ~= "string" or key == "" then
		return nil
	end
	local extras = Published("extras")
	if not extras then
		return nil
	end
	local datasets = extras.datasets
	if type(datasets) ~= "table" then
		return nil
	end
	local ds = datasets[key]
	if type(ds) ~= "table" then
		return nil
	end
	return ds
end

--- Deduplicated, sorted positive item IDs of one raw list, or nil when it is not a list with usable entries.
---@param raw any
---@return integer[]|nil
local function NormalizeBisIdList(raw)
	if type(raw) ~= "table" then
		return nil
	end
	local seen = {}
	local out = {}
	for i = 1, #raw do
		local id = math.floor(tonumber(raw[i]) or 0)
		if id > 0 and not seen[id] then
			seen[id] = true
			out[#out + 1] = id
		end
	end
	if #out == 0 then
		return nil
	end
	return out
end

--- The classes of one BiS dataset (the shipped Agio.BisShort, or the Agio Sync `bis_leveling` dataset): `class_item_ids`
--- (token -> ids) and the optional ordered `classes` list (id, token). A malformed class entry is ignored. nil when the
--- dataset has no class metadata; a dataset without the ordered list still works, its tokens read in alphabetical order.
---@param ds table|nil
---@return table[]|nil { { token, id, itemIds, itemCount }, ... }
local function ReadBisClasses(ds)
	if type(ds) ~= "table" or type(ds.class_item_ids) ~= "table" then
		return nil
	end
	local byToken = ds.class_item_ids
	local classes = {}
	local consumed = {}
	local meta = ds.classes
	if type(meta) == "table" then
		for i = 1, #meta do
			local entry = meta[i]
			local token = type(entry) == "table" and tostring(entry.token or entry.file or "") or ""
			if token ~= "" and not consumed[token] then
				local ids = NormalizeBisIdList(byToken[token])
				if ids then
					consumed[token] = true
					classes[#classes + 1] = {
						token = token,
						id = tonumber(entry.id),
						itemIds = ids,
						itemCount = #ids,
					}
				end
			end
		end
	end
	local leftovers = {}
	for token in pairs(byToken) do
		if type(token) == "string" and token ~= "" and not consumed[token] then
			leftovers[#leftovers + 1] = token
		end
	end
	table.sort(leftovers)
	for i = 1, #leftovers do
		local token = leftovers[i]
		local ids = NormalizeBisIdList(byToken[token])
		if ids then
			classes[#classes + 1] = { token = token, itemIds = ids, itemCount = #ids }
		end
	end
	if #classes == 0 then
		return nil
	end
	return classes
end

-- The joined BiS list (shipped + Agio Sync), built once and kept while the Sync dataset and the shipped table are the same
-- tables. Dropped when a pricebook table is published (PRICEBOOK_PUBLISHED). Shape: { shipped, syncDs, hasSync, classes,
-- classless, itemIds }.
local bisCache = nil

--- Joins the shipped list (Data/BisShort.lua) with one Agio Sync dataset. A class token in both lists is one class with the
--- union of its ids, its id taken from the first list that has it; the shipped classes come first, then the Sync-only ones.
--- Ids of the Sync flat list that belong to no class are `classless`: they have no class to disable, so they stay in.
---@param syncDs table|nil
---@return table
local function BuildBisList(shippedDs, syncDs)
	local byToken = {}
	local order = {}
	local function AddClasses(list)
		for i = 1, #list do
			local cls = list[i]
			local merged = byToken[cls.token]
			if not merged then
				merged = { token = cls.token, id = cls.id, ids = {} }
				byToken[cls.token] = merged
				order[#order + 1] = merged
			end
			if merged.id == nil then
				merged.id = cls.id
			end
			for j = 1, #cls.itemIds do
				merged.ids[cls.itemIds[j]] = true
			end
		end
	end
	local shipped = ReadBisClasses(shippedDs) or {}
	local synced = ReadBisClasses(syncDs) or {}
	AddClasses(shipped)
	AddClasses(synced)

	local classes = nil
	local union = {}
	local seen = {}
	if #order > 0 then
		classes = {}
		for i = 1, #order do
			local merged = order[i]
			local ids = {}
			for id in pairs(merged.ids) do
				ids[#ids + 1] = id
			end
			table.sort(ids)
			classes[i] = { token = merged.token, id = merged.id, itemIds = ids, itemCount = #ids }
			for j = 1, #ids do
				if not seen[ids[j]] then
					seen[ids[j]] = true
					union[#union + 1] = ids[j]
				end
			end
		end
	end

	local classless = {}
	local flat = syncDs and NormalizeBisIdList(syncDs.item_ids) or nil
	if flat then
		for i = 1, #flat do
			if not seen[flat[i]] then
				seen[flat[i]] = true
				classless[#classless + 1] = flat[i]
				union[#union + 1] = flat[i]
			end
		end
	end
	table.sort(classless)
	table.sort(union)
	return {
		shipped = shippedDs,
		syncDs = syncDs,
		hasSync = #synced > 0 or flat ~= nil,
		classes = classes,
		classless = classless,
		itemIds = #union > 0 and union or nil,
	}
end

--- The joined BiS list, from the cache while the shipped table and the Agio Sync dataset are the same tables.
---@return table
local function CurrentBisList()
	local shippedDs = Agio.BisShort
	local syncDs = Bridge.GetExtraDataset("bis_leveling")
	if bisCache == nil or bisCache.shipped ~= shippedDs or bisCache.syncDs ~= syncDs then
		bisCache = BuildBisList(shippedDs, syncDs)
	end
	return bisCache
end

--- Classes of the BiS list with their item IDs: the shipped classes joined with the Agio Sync ones (see BuildBisList), or nil
--- when neither has class metadata. The tables are read-only: they are the cache's own.
---@return table[]|nil { { token, id, itemIds, itemCount }, ... }
function Bridge.GetBisLevelingClasses()
	return CurrentBisList().classes
end

--- Every item ID of the BiS list, deduplicated and sorted: the shipped list and the Agio Sync one, each ID once. nil when
--- both are empty. The table is read-only: it is the cache's own.
---@return integer[]|nil
function Bridge.GetBisLevelingItemIds()
	return CurrentBisList().itemIds
end

--- Item IDs of the BiS classes not explicitly disabled in `denyMap` (token -> false), plus the classless Agio Sync IDs,
--- deduplicated and sorted. nil when there are no classes at all (the caller then uses the flat list).
---@param denyMap table|nil
---@return integer[]|nil
function Bridge.GetBisLevelingItemIdsForClasses(denyMap)
	local current = CurrentBisList()
	if not current.classes then
		return nil
	end
	local seen = {}
	local out = {}
	for i = 1, #current.classes do
		local cls = current.classes[i]
		if type(denyMap) ~= "table" or denyMap[cls.token] ~= false then
			for j = 1, #cls.itemIds do
				local id = cls.itemIds[j]
				if not seen[id] then
					seen[id] = true
					out[#out + 1] = id
				end
			end
		end
	end
	for i = 1, #current.classless do
		local id = current.classless[i]
		if not seen[id] then
			seen[id] = true
			out[#out + 1] = id
		end
	end
	table.sort(out)
	return out
end

--- True when Agio Sync published the BiS list (a class list or a flat one), which names the category "BiS Leveling".
---@return boolean
function Bridge.HasBisSyncList()
	return CurrentBisList().hasSync == true
end

-- ---------------------------------------------------------------------------
-- Optional external desktop-app fallback (TradeSkillMaster_AppHelper / TSM_API)
-- ---------------------------------------------------------------------------
-- Agio Sync always wins when it has a price for an item. When Sync lacks an item, this adapter reads the data of
-- TradeSkillMaster_AppHelper, then the TSM_API surface. The AppHelper file loads before the login and carries every house
-- of the region, so its blocks wait in extBlocks until the character's house is known; only that house is parsed. The blocks
-- of the other faction's house wait until that house is asked for. The file has no neutral house.

local EXT_SURFACE_NAME = "TSM_API"
local EXT_ADDON_NAME = "TradeSkillMaster"
local EXT_SUPPORTED_SOURCES = {
	dbminbuyout = true,
	dbmarket = true,
	dbhistorical = true,
	dbregionsaleavg = true,
	dbregionmarketavg = true,
	vendorsell = true,
	destroy = true,
	smartavgbuy = true,
}

local extBlocks = {} ---@type { tag: string, scope: string, data: string }[]  blocks not parsed yet
local extRows = {} ---@type table<string, table>  "i:<id>" -> { lowest, typical, recent, longTerm, listings, salesPerDay }
local extOther = nil ---@type { house: string, blocks: table[], rows: table|nil, downloadTime: number }|nil  the other faction's house
local extDownloadTime = 0 -- newest downloadTime of the price blocks of the character's house
local appHelperHookWrapper = nil

-- Blocks named after a house ("Normal-Horde").
local EXT_REALM_TAGS = {
	AUCTIONDB_NON_COMMODITY_DATA = true,
	AUCTIONDB_NON_COMMODITY_SCAN_STAT = true,
	AUCTIONDB_NON_COMMODITY_HISTORICAL = true,
}

-- Prices of a region-wide house, named after the region ("Forever-US").
local EXT_COMMODITY_TAGS = {
	AUCTIONDB_COMMODITY_DATA = true,
	AUCTIONDB_COMMODITY_SCAN_STAT = true,
	AUCTIONDB_COMMODITY_HISTORICAL = true,
}

-- Demand of the region. The blocks with the region's average prices are not read: they are not the price of any house.
local EXT_REGION_TAGS = {
	AUCTIONDB_REGION_SALE = true,
}

-- The desktop app writes the units sold per day multiplied by this number.
local EXT_SOLD_PER_DAY_SCALE = 1000

-- A number of the payload (base 32). tonumber reads 32 bits only, so a longer token is read in two halves.
---@param tok string|nil
---@return number|nil
local function ParseBase32(tok)
	if type(tok) ~= "string" then
		return nil
	end
	if #tok <= 6 then
		return tonumber(tok, 32)
	end
	local low, high = tonumber(tok:sub(-6), 32), tonumber(tok:sub(1, -7), 32)
	return low and high and (low + high * 2 ^ 30) or nil
end

-- Reads one block into `into`. A row with a modifier ("i:285282::i1", an item level) is another price than the plain item
-- and is left out: the plain item has its own row.
---@param data string
---@param into table<string, table>
---@return number rows, number downloadTime
local function ParseBlock(data, into)
	local downloadTime = tonumber(data:match("downloadTime%s*=%s*(%d+)")) or 0
	local fields = data:match("fields%s*=%s*(%b{})")
	local rows = data:match("data%s*=%s*(%b{})")
	if not fields or not rows then
		return 0, 0
	end
	local names = {}
	for name in fields:gmatch('"([^"]+)"') do
		names[#names + 1] = name
	end
	if names[1] ~= "itemString" then
		return 0, 0
	end
	local count = 0
	for item, values in rows:gmatch('{"?([^,"{}]+)"?,([^{}]+)}') do
		local id = item:match("^i:(%d+)$") or item:match("^(%d+)$")
		if id then
			local key = "i:" .. id
			local entry = into[key] or {}
			local col = 1
			for token in values:gmatch("[^,]+") do
				col = col + 1
				local name, value = names[col], ParseBase32(token)
				if value and value > 0 then
					if name == "minBuyout" then
						entry.lowest = value
					elseif name == "marketValue" then
						entry.typical = value
					elseif name == "marketValueRecent" then
						entry.recent = value
					elseif name == "historical" then
						entry.longTerm = value
					elseif name == "numAuctions" then
						entry.listings = value
					elseif name == "regionSoldPerDay" then
						entry.salesPerDay = value / EXT_SOLD_PER_DAY_SCALE
					end
				end
			end
			if next(entry) ~= nil then
				into[key] = entry
				count = count + 1
			end
		end
	end
	return count, downloadTime
end

-- Parses the waiting blocks of the character's house and region, and drops the others. Does nothing until the house is
-- known: a block is never read for a house that is only guessed.
local function EnsureExternal()
	if #extBlocks == 0 then
		return
	end
	EnsureScopes()
	if not active.realm then
		return
	end
	local blocks = extBlocks
	extBlocks = {}
	local startMs = type(_G.debugprofilestop) == "function" and _G.debugprofilestop() or nil
	local house, region = Fold(active.realm), Fold(active.region)
	local otherFaction = active.faction == "Horde" and "Alliance" or "Horde"
	local otherScope = active.ruleset and Fold(active.ruleset .. "-" .. otherFaction) or nil
	local other = { house = otherFaction:lower(), blocks = {}, rows = nil, downloadTime = 0 }
	local rows, used = 0, 0
	for i = 1, #blocks do
		local block = blocks[i]
		local isHouse = EXT_REALM_TAGS[block.tag] == true
		local wanted = isHouse and house or region
		if wanted ~= nil and Fold(block.scope) == wanted then
			local count, downloadTime = ParseBlock(block.data, extRows)
			rows = rows + count
			used = used + 1
			if count > 0 and not EXT_REGION_TAGS[block.tag] then
				extDownloadTime = math.max(extDownloadTime, downloadTime)
			end
		elseif isHouse and otherScope ~= nil and Fold(block.scope) == otherScope then
			other.blocks[#other.blocks + 1] = block
		end
	end
	extOther = #other.blocks > 0 and other or nil
	allKeysCache = nil
	dataVersion = dataVersion + 1
	local durMs = startMs and math.max(0, _G.debugprofilestop() - startMs) or nil
	Agio.Log("info", "provider", "external.app.parsed", "Desktop-app prices of the active house read", {
		house = active.realm,
		region = active.region or "none",
		blocks = #blocks,
		used = used,
		rows = rows,
		downloadTime = extDownloadTime,
	}, durMs)
end

--- Keeps one block of the TradeSkillMaster_AppHelper file. It is parsed once the character's house is known.
---@param tag string
---@param scope string  the house ("Normal-Horde") or the region ("Forever-US") of the block
---@param data string  the block, as the desktop app wrote it
---@return boolean kept
function Bridge.IngestExternalAppData(tag, scope, data)
	if type(scope) ~= "string" or type(data) ~= "string"
		or not (EXT_REALM_TAGS[tag] or EXT_COMMODITY_TAGS[tag] or EXT_REGION_TAGS[tag]) then
		return false
	end
	extBlocks[#extBlocks + 1] = { tag = tag, scope = scope, data = data }
	return true
end

--- Installs or wraps _G.TSM_APPHELPER_LOAD_DATA so both TradeSkillMaster and Agio receive AppHelper payloads.
---@return boolean
function Bridge.InstallExternalAppHook()
	local prev = rawget(_G, "TSM_APPHELPER_LOAD_DATA")
	if prev == appHelperHookWrapper and type(prev) == "function" then
		return true
	end
	appHelperHookWrapper = function(tag, realmOrRegion, data)
		if type(prev) == "function" then
			Agio.SafeCall("provider", "external.app.forward", prev, tag, realmOrRegion, data)
		end
		Agio.SafeCall("provider", "external.app.ingest", Bridge.IngestExternalAppData, tag, realmOrRegion, data)
	end
	_G.TSM_APPHELPER_LOAD_DATA = appHelperHookWrapper
	return true
end

local function ParseExtItemID(item)
	if type(item) == "number" then
		return item > 0 and math.floor(item) or nil
	end
	if type(item) ~= "string" then
		return nil
	end
	local id = item:match("^i:(%d+)$") or item:match("item:(%d+)") or item:match("^(%d+)$")
	local num = id and tonumber(id) or nil
	return num and num > 0 and math.floor(num) or nil
end

local function PositiveCopper(v)
	local n = tonumber(v)
	if n and n > 0 then
		return math.floor(n + 0.5)
	end
	return nil
end

local function HasExternalApi()
	local loaded = _G.C_AddOns and _G.C_AddOns.IsAddOnLoaded and _G.C_AddOns.IsAddOnLoaded(EXT_ADDON_NAME)
	if loaded == nil and _G.IsAddOnLoaded then
		loaded = _G.IsAddOnLoaded(EXT_ADDON_NAME)
	end
	if loaded then
		return true
	end
	local root = _G[EXT_SURFACE_NAME]
	return type(root) == "table" and not root._isAgioBridge
end

-- The row of one item of the file, in the shape of GetItemPrices. fromApp marks it: its age is the age of the file, so the
-- history dates it with that and not with today.
---@param entry table|nil
---@param downloadTime number
---@return table|nil
local function ExternalRow(entry, downloadTime)
	if not entry then
		return nil
	end
	local priced = downloadTime > 0 and (entry.lowest or entry.typical or entry.recent or entry.longTerm)
	return {
		lowest = entry.lowest,
		typical = entry.typical or entry.recent,
		recent = entry.recent,
		longTerm = entry.longTerm,
		salesPerDay = entry.salesPerDay,
		listings = entry.listings,
		asOfDay = priced and math.floor(downloadTime / 86400) or nil,
		asOfHour = priced and math.floor(downloadTime / 3600) or nil,
		source = "provider",
		fromApp = true,
	}
end

local function ReadExternalAppItem(key)
	EnsureExternal()
	return ExternalRow(extRows[key], extDownloadTime)
end

-- The rows of the other faction's house and their download time. Its blocks are parsed the first time that house is read.
---@param houseKey string
---@return table<string, table>|nil rows, number downloadTime
local function OtherHouseRows(houseKey)
	EnsureExternal()
	local other = extOther
	if not other or other.house ~= houseKey then
		return nil, 0
	end
	if not other.rows then
		other.rows = {}
		for i = 1, #other.blocks do
			local count, downloadTime = ParseBlock(other.blocks[i].data, other.rows)
			if count > 0 then
				other.downloadTime = math.max(other.downloadTime, downloadTime)
			end
		end
		Agio.Log("debug", "provider", "external.app.other_house", "Desktop-app prices of the other faction's house read", {
			house = houseKey,
			blocks = #other.blocks,
			downloadTime = other.downloadTime,
		})
		other.blocks = {}
	end
	return other.rows, other.downloadTime
end

---@param houseKey string
---@param key string
---@return table|nil
local function ReadExternalOtherHouse(houseKey, key)
	local rows, downloadTime = OtherHouseRows(houseKey)
	return rows and ExternalRow(rows[key], downloadTime) or nil
end

--- The newest downloadTime (unix seconds) of the desktop-app prices of the character's house, or 0.
---@return number
function Bridge.GetExternalDownloadTime()
	EnsureExternal()
	return extDownloadTime
end

--- Returns a sorted array of the item keys ("i:<id>") of the desktop-app data.
---@return string[]
function Bridge.GetExternalItemKeys()
	EnsureExternal()
	local out = {}
	for key in pairs(extRows) do
		out[#out + 1] = key
	end
	table.sort(out)
	return out
end

local function ReadExternalApiItem(key)
	if not HasExternalApi() then
		return nil
	end
	local root = _G[EXT_SURFACE_NAME]
	if type(root) ~= "table" or type(root.GetCustomPriceValue) ~= "function" then
		return nil
	end
	local id = ParseExtItemID(key)
	if not id then
		return nil
	end
	local itemStr = "i:" .. tostring(id)
	local function Query(src)
		local ok, val = Agio.SafeCall("provider", "external.price", root.GetCustomPriceValue, src, itemStr)
		if ok and type(val) == "number" and val > 0 then
			return val
		end
		return nil
	end
	local lowest = PositiveCopper(Query("DBMinBuyout"))
	local typical = PositiveCopper(Query("DBMarket"))
	local longTerm = PositiveCopper(Query("DBHistorical"))
	local sold = Query("DBRegionSoldPerDay")
	if not (lowest or typical or longTerm or sold) then
		return nil
	end
	return {
		lowest = lowest,
		typical = typical,
		longTerm = longTerm,
		salesPerDay = sold,
		source = "provider",
		fromApp = true,
	}
end

--- Reads the external addon's house-scoped item row (own house only; region values excluded).
--- Also reads DBRecent and DBNumAuctions for Agio_Import when desktop app data with a timestamp is present.
---@param key string
---@return table|nil
function Bridge.ReadExternalApiItem(key)
	local row = ReadExternalApiItem(key)
	if not row then
		return nil
	end
	local recent, listings = nil, nil
	if HasExternalApi() then
		local root = _G[EXT_SURFACE_NAME]
		local id = ParseExtItemID(key)
		if id and type(root) == "table" and type(root.GetCustomPriceValue) == "function" then
			local itemStr = "i:" .. tostring(id)
			local okR, vR = Agio.SafeCall("provider", "external.recent", root.GetCustomPriceValue, "DBRecent", itemStr)
			if okR then
				recent = PositiveCopper(vR)
			end
			local okN, vN = Agio.SafeCall("provider", "external.listings", root.GetCustomPriceValue, "DBNumAuctions", itemStr)
			if okN and type(vN) == "number" and vN > 0 then
				listings = math.floor(vN + 0.5)
			end
		end
	end
	return {
		lowest = row.lowest,
		median = row.typical,
		recent = recent,
		longTerm = row.longTerm,
		listings = listings,
	}
end

--- Reads region-only market data (average sale price, sale rate 0..1, units sold per day).
--- Never returned as the price of a house.
---@param key string
---@return table|nil
function Bridge.GetExternalRegionData(key)
	if not HasExternalApi() then
		return nil
	end
	local root = _G[EXT_SURFACE_NAME]
	if type(root) ~= "table" or type(root.GetCustomPriceValue) ~= "function" then
		return nil
	end
	local id = ParseExtItemID(key)
	if not id then
		return nil
	end
	local itemStr = "i:" .. tostring(id)
	local function Query(src)
		local ok, val = Agio.SafeCall("provider", "external.region", root.GetCustomPriceValue, src, itemStr)
		if ok and type(val) == "number" and val > 0 then
			return val
		end
		return nil
	end
	local saleAvg = PositiveCopper(Query("DBRegionSaleAvg"))
	local saleRate = Query("DBRegionSaleRate")
	local soldPerDay = Query("DBRegionSoldPerDay")
	if not (saleAvg or saleRate or soldPerDay) then
		return nil
	end
	return {
		region = Bridge.ResolveExternalRegion(),
		regionSaleAvg = saleAvg,
		regionSaleRate = saleRate,
		regionSoldPerDay = soldPerDay,
	}
end

--- Resolves the external addon's Forever region name ("Forever-<PORTAL>" or "Forever-HC-<PORTAL>" on Hardcore).
---@return string|nil
function Bridge.ResolveExternalRegion()
	local scope = Bridge.GetActiveRegionRuleset()
	if type(scope) ~= "string" then
		return nil
	end
	local region, ruleset = scope:match("^([^.]+)%.(.+)$")
	if not region or not ruleset then
		return nil
	end
	local isHardcore = ruleset:lower() == "hardcore"
	return (isHardcore and "Forever-HC-" or "Forever-") .. region:upper()
end

--- True when the external addon API is real (not Agio's bridge) and has snapshot data from its desktop app.
---@return boolean
function Bridge.HasExternalData()
	local root = _G[EXT_SURFACE_NAME]
	if type(root) ~= "table" or root._isAgioBridge == true then
		return false
	end
	if type(root.GetCustomPriceValue) ~= "function" then
		return false
	end
	if (Bridge.GetExternalDownloadTime() or 0) > 0 then
		return true
	end
	-- Probe with a common Classic/Forever reagent (Linen Cloth, 2589) to check whether the desktop app populated prices.
	for _, src in ipairs({ "DBMarket", "DBMinBuyout", "DBRegionSaleAvg" }) do
		local ok, val = Agio.SafeCall("provider", "external.probe", root.GetCustomPriceValue, src, "i:2589")
		if ok and type(val) == "number" and val > 0 then
			return true
		end
	end
	return false
end

local function ReadExternalItem(key)
	local row = ReadExternalAppItem(key)
	if row and (row.lowest or row.typical or row.longTerm) then
		return row
	end
	-- The file has no price of this house for the item (at most the region's demand): the other addon may have one.
	local api = ReadExternalApiItem(key)
	if not api then
		return row and row.salesPerDay and row or nil
	end
	api.salesPerDay = api.salesPerDay or (row and row.salesPerDay) or nil
	return api
end

--- Installs the TSM_API compatibility surface unless TradeSkillMaster is already loaded.
---@return boolean installed
function Bridge.InstallExternalApiBridge()
	if HasExternalApi() then
		if Agio.Log then
			Agio.Log("info", "provider", "external.bridge.skip", "External auction addon is loaded; compatibility bridge disabled")
		end
		return false
	end

	local api = { _isAgioBridge = true }
	function api.ToItemString(item)
		local id = ParseExtItemID(item)
		return id and ("i:" .. tostring(id)) or nil
	end
	function api.IsCustomPriceValid(priceSource)
		if type(priceSource) ~= "string" then
			return false
		end
		return EXT_SUPPORTED_SOURCES[priceSource:lower():match("^%s*(.-)%s*$")] == true
	end
	function api.GetCustomPriceValue(priceSource, itemString)
		local AuctionApi = Agio.AuctionApi
		if not AuctionApi or type(priceSource) ~= "string" then
			return nil
		end
		local key = priceSource:lower():match("^%s*(.-)%s*$")
		if not key or not EXT_SUPPORTED_SOURCES[key] then
			return nil
		end
		local id = ParseExtItemID(itemString)
		if not id then
			return nil
		end
		if key == "vendorsell" then
			return AuctionApi.VendorPrice(id)
		end
		if key == "destroy" then
			return AuctionApi.DisenchantPrice(id)
		end
		return AuctionApi.Price(id)
	end
	_G[EXT_SURFACE_NAME] = api
	if Agio.Log then
		Agio.Log("info", "provider", "external.bridge.installed", "External price API compatibility bridge installed")
	end
	return true
end

-- True when a row has a price: a lowest, a typical or a longTerm value. A salesPerDay or listings alone is no price.
---@param row table|nil
---@return boolean
local function HasPrice(row)
	return row ~= nil and (row.lowest ~= nil or row.typical ~= nil or row.longTerm ~= nil)
end

-- The row of one item from the Agio Sync row (sync) and the desktop-app row (app, fromApp), in the shape of GetItemPrices.
-- A Sync row with a price wins as a whole and is returned as it is. Otherwise, when the app row has a price, the result is a
-- new row with the app's prices, dates, listings and provenance (fromApp = true), and the Sync row's salesPerDay when it has
-- one. Neither input is changed. nil when neither row has a price.
---@param sync table|nil
---@param app table|nil
---@return table|nil
local function MergeItemPrices(sync, app)
	if HasPrice(sync) then
		return sync
	end
	if not app or not HasPrice(app) then
		return nil
	end
	return {
		lowest = app.lowest,
		typical = app.typical,
		recent = app.recent,
		longTerm = app.longTerm,
		listings = app.listings,
		salesPerDay = (sync and sync.salesPerDay) or app.salesPerDay,
		asOfHour = app.asOfHour,
		asOfDay = app.asOfDay,
		source = "provider",
		fromApp = true,
	}
end

-- Prices of an item from the pricebook: { lowest, typical, recent, longTerm, listings, salesPerDay, asOfHour, asOfDay,
-- source }, or nil when the pricebook has no price or demand for it. Every value is nil when the pricebook has none for
-- that field. asOfHour is the UTC hour key of the row (nil without the column); asOfDay is its UTC day key, else the day of
-- the pricebook's as_of_date. Falls back to optional external desktop-app data when Agio Sync has no price for the item (see
-- MergeItemPrices); such a row carries fromApp = true.
---@param itemKey string|number|table
---@return table|nil
function Bridge.GetItemPrices(itemKey)
	local key = NormalizeKey(itemKey)
	if not key then
		return nil
	end
	local row = ReadPricebookItem(key)
	if HasPrice(row) then
		row.source = "provider"
		return row
	end
	if not Bridge.HasActivePricebook() and Agio.WebPrices then
		EnsureScopes()
		local own = active.faction and Slug(active.faction) or nil
		local web = own and Agio.WebPrices.ReadItem(own, key) or nil
		if HasPrice(web) then
			return web
		end
	end
	local app = ReadExternalItem(key)
	if HasPrice(app) then
		return MergeItemPrices(row, app)
	end
	if row and row.salesPerDay then
		row.source = "provider"
		return row
	end
	return app
end

-- ---------------------------------------------------------------------------
-- Agio Sync houses (pricebook_houses.lua, ns.PricebookHouses): the neutral and the faction houses of the region
-- ---------------------------------------------------------------------------

-- Region and ruleset of the active scopes as the houses file names them ("us.normal", "us.roleplay_pvp"). nil while the
-- region or the ruleset is unresolved.
---@return string|nil
function Bridge.GetActiveRegionRuleset()
	EnsureScopes()
	local code = RulesetCode(active.ruleset)
	local region = nil
	if type(active.region) == "string" then
		region = active.region:match("^Forever%-HC%-(%u%u)$") or active.region:match("^Forever%-(%u%u)$")
	end
	if not code or not region then
		return nil
	end
	return Slug(region) .. "." .. code
end

-- The loaded houses file when it is for the active region and ruleset, else the matching realm slot, else nil. A file
-- of another market is never read (its prices would not be this realm's); the mismatch is logged once.
---@return table|nil
local function HousesBook()
	local book = Published("houses")
	local scopeFn = Bridge.GetActiveRegionRuleset
	if housesCheck.book == book and housesCheck.version == scopeCacheVersion and housesCheck.fn == scopeFn then
		return housesCheck.result
	end
	local scope = scopeFn()
	local result = nil
	if scope then
		if type(book) == "table" and type(book.houses) == "table" and next(book.houses) ~= nil then
			local fileScope = tostring(book.region) .. "." .. tostring(book.ruleset)
			if fileScope == scope then
				result = book
			elseif not warnedHousesScope then
				warnedHousesScope = true
				Agio.Log("warn", "provider", "houses.scope", "Pricebook houses are of another region or ruleset: not read", {
					fileScope = fileScope,
					activeScope = scope,
				})
			end
		end
		if not result then
			result = ActiveRealmBook("houses")
		end
	end
	housesCheck.book = book
	housesCheck.fn = scopeFn
	housesCheck.version = scopeCacheVersion
	housesCheck.result = result
	return result
end

-- ---------------------------------------------------------------------------
-- The own house: the faction of the active pricebook. Its prices come from the active pricebook rows, so the own house
-- never needs the houses file (an older Agio Sync may still write its block there: the active row wins).
-- ---------------------------------------------------------------------------

--- The house key of the active pricebook ('horde' or 'alliance': series.faction of its header), nil without a header. With no
--- pricebook at all it is the character's faction: its prices come from the desktop-app data then.
---@return string|nil
local function OwnHouseKey()
	local pb = GetPricebookData()
	if not pb then
		EnsureScopes()
		return active.faction and Slug(active.faction) or nil
	end
	local series = pb.series
	if type(series) ~= "table" or type(series.faction) ~= "string" then
		return nil
	end
	local key = Slug(series.faction)
	return key ~= "" and key or nil
end

---@param houseKey any
---@return boolean
local function IsOwnHouse(houseKey)
	local own = OwnHouseKey()
	return own ~= nil and type(houseKey) == "string" and Slug(houseKey) == own
end

--- The figures of one item in the active pricebook, else in the desktop-app data, in the shape of a house row (GetHouseItemPrices). nil without a price.
--- The same rule as GetItemPrices (MergeItemPrices). A pricebook row with no price is kept when the desktop-app data has none
--- either, so a row with only listings or salesPerDay still answers.
---@param itemKey string|number|table
---@return table|nil
local function ActiveHousePrices(itemKey)
	local key = NormalizeKey(itemKey)
	if not key then
		return nil
	end
	local sync = ReadPricebookItem(key)
	local row = sync
	if not HasPrice(sync) then
		local app = ReadExternalAppItem(key)
		row = MergeItemPrices(sync, app) or (sync and (sync.salesPerDay or sync.listings) and sync) or app
	end
	if not row or not (row.lowest or row.typical or row.longTerm or row.salesPerDay or row.listings) then
		return nil
	end
	return {
		lowest = row.lowest,
		typical = row.typical,
		longTerm = row.longTerm,
		recent = row.recent,
		salesPerDay = row.salesPerDay,
		listings = row.listings,
		asOfDay = row.asOfDay,
		asOfHour = row.asOfHour,
	}
end

-- ---------------------------------------------------------------------------
-- Houses on demand: the other houses' prices are in the Agio_Houses addon (pricebook_houses.lua). It is loaded the first
-- time another house is read, once per session, and before the first read at login when Agio_Deals is on. A tooltip
-- loads it only through EnsureHouses, and only for a house other than the own one, which never loads it.
-- ---------------------------------------------------------------------------

local HOUSES_ADDON = "Agio_Houses"
-- A failed load (Agio_Houses missing or disabled) is not retried in this session: one warn, then the other houses stay off
-- until the next reload. A published houses file (Agio_Houses loaded by anyone) clears it.
local housesUnavailable = false
-- The login preload waits this long after the player enters the world (seconds).
local HOUSES_PRELOAD_DELAY_S = 10
local preloadScheduled = false

--- Loads Agio_Houses when the houses file is not published yet. True when it is published afterwards. A load is logged with
--- its duration; a failure is one warn, and no other attempt is made in this session.
---@param reason string  who needs the other houses, for the log
---@return boolean
local function EnsureHouses(reason)
	if Published("houses") ~= nil then
		return true
	end
	if ActiveRealmBook(reason) ~= nil then
		return true
	end
	local scope = Bridge.GetActiveRegionRuleset()
	if scope and CurrentFilesAreOtherRealm(scope) then
		return false
	end
	if housesUnavailable then
		return false
	end
	local addons = Agio.AddonsAdapter
	if not addons or type(addons.Load) ~= "function" then
		housesUnavailable = true
		Agio.Log("warn", "pricebook", "houses.load.failed", "The addon list is missing: the other houses stay off", {
			addon = HOUSES_ADDON,
			reason = reason,
		})
		return false
	end
	local started = ProfileMs()
	local loaded = addons.Load(HOUSES_ADDON)
	local ms = math.floor(ProfileMs() - started + 0.5)
	if loaded and Published("houses") ~= nil then
		Agio.Log("info", "pricebook", "houses.load", "Other houses' prices loaded on demand", {
			addon = HOUSES_ADDON,
			reason = reason,
		}, ms)
		return true
	end
	housesUnavailable = true
	Agio.Log("warn", "pricebook", "houses.load.failed", "Other houses' prices did not load: they stay off until a reload", {
		addon = HOUSES_ADDON,
		reason = reason,
		loaded = loaded == true,
	}, ms)
	return false
end

--- The houses file for one house. Another house ensures Agio_Houses first; the own house reads the file only when it is
--- loaded already (it is answered from the active pricebook first).
---@param houseKey any
---@param reason string
---@return table|nil
local function HousesBookFor(houseKey, reason)
	if not IsOwnHouse(houseKey) then
		EnsureHouses(reason)
	end
	return HousesBook()
end

-- Column name -> position of one house table, built once per house table (weak keys: a new houses file is read at once).
-- The index of a house table is read on every item lookup, so it is not rebuilt each time.
local houseColumnsCache = setmetatable({}, { __mode = "k" })

---@param house table  one entry of the houses file's houses map
---@return table<string, integer>  column name -> position (empty when the house has no columns)
local function HouseColumnIndex(house)
	local idx = houseColumnsCache[house]
	if idx then
		return idx
	end
	idx = {}
	if type(house.columns) == "table" then
		for i = 1, #house.columns do
			idx[house.columns[i]] = i
		end
	end
	houseColumnsCache[house] = idx
	return idx
end

-- Number of columns of one house table (0 when the house has none).
---@param house table
---@return integer
local function HouseColumnCount(house)
	return type(house.columns) == "table" and #house.columns or 0
end

-- Newest asOfHour of one rows table (the largest hour key of its rows at the column position pos), built once per rows
-- table (weak keys). false when no row has a positive value, so the scan of the rows is not repeated.
local houseNewestHourCache = setmetatable({}, { __mode = "k" })

---@param rows table|nil  the data of a house, or the item rows of the active pricebook
---@param pos integer|nil  the position of the asOfHour column
---@return number|nil  UTC hour key (unix seconds // 3600) of the newest row
local function NewestHourOf(rows, pos)
	if type(rows) ~= "table" or not pos then
		return nil
	end
	local cached = houseNewestHourCache[rows]
	if cached ~= nil then
		return cached or nil
	end
	---@type number|false
	local newest = false
	for _, row in pairs(rows) do
		local v = tonumber(PackedRow.Field(row, pos))
		if v and v > 0 and (not newest or v > newest) then
			newest = v
		end
	end
	houseNewestHourCache[rows] = newest
	return newest or nil
end

-- Sorted, deduplicated item ids of one rows table (the numeric keys), built once per table (weak keys).
local houseItemIdsCache = setmetatable({}, { __mode = "k" })

---@param data any  a rows table: the data of a house, or the item rows of the active pricebook
---@return integer[]  ascending ids; the returned table is cached and must not be modified
local function ItemIdsOf(data)
	if type(data) ~= "table" then
		return {}
	end
	local cached = houseItemIdsCache[data]
	if cached then
		return cached
	end
	local seen, ids = {}, {}
	for rawKey in pairs(data) do
		local id = tonumber(rawKey)
		if id and id > 0 and id % 1 == 0 and not seen[id] then
			seen[id] = true
			ids[#ids + 1] = id
		end
	end
	table.sort(ids)
	houseItemIdsCache[data] = ids
	return ids
end

-- The row of an item in the Agio Sync houses file (see Bridge.GetHouseItemPrices).
---@param houseKey string
---@param itemKey string|number|table
---@return table|nil
local function HousesFileRow(houseKey, itemKey)
	local book = HousesBookFor(houseKey, "prices")
	local house = book and book.houses[houseKey] or nil
	if type(house) ~= "table" or type(house.data) ~= "table" then
		return nil
	end
	local id = Agio.ItemKey and Agio.ItemKey.ToID(itemKey) or nil
	if not id then
		return nil
	end
	local row = PackedRow.Cached(house.data[id] or house.data[tostring(id)], HouseColumnCount(house))
	if type(row) ~= "table" then
		return nil
	end
	---@cast book -nil -- house is read from book: a table here, so book is set
	local idx = HouseColumnIndex(house)
	local noVal = tonumber(book.no_value) or 0
	local function positive(colName)
		local pos = idx[colName]
		local v = pos and tonumber(row[pos]) or nil
		if v and v > noVal then
			return v
		end
		return nil
	end
	return {
		lowest = positive("lowest"),
		typical = positive("typical"),
		longTerm = positive("longTerm"),
		recent = positive("recent"),
		salesPerDay = positive("salesPerDay"),
		listings = positive("listings"),
		asOfDay = positive("asOfDay") or DayKeyOfIso(house.as_of_date),
		asOfHour = positive("asOfHour"),
	}
end

-- The salesPerDay field of one item id in the Agio Sync houses file, read with PackedRow.Field so scanning a whole house
-- never populates or thrashes PackedRow.Cached. Same scope checks as HousesFileRow (via HousesBookFor).
---@param houseKey string
---@param id integer|string
---@return number|nil
local function HousesFileSalesPerDay(houseKey, id)
	local book = HousesBookFor(houseKey, "prices")
	local house = book and book.houses[houseKey] or nil
	if type(house) ~= "table" or type(house.data) ~= "table" then
		return nil
	end
	local pos = HouseColumnIndex(house).salesPerDay
	if not pos then
		return nil
	end
	local raw = house.data[id] or house.data[tostring(id)]
	if raw == nil then
		return nil
	end
	local v = tonumber(PackedRow.Field(raw, pos))
	---@cast book -nil -- house is read from book: a table here, so book is set
	local noVal = tonumber(book.no_value) or 0
	if v and v > noVal then
		return v
	end
	return nil
end

--- Units sold per day of one item id in one house of the region, read without decoding the full row or touching
--- PackedRow.Cached. Checks the same region/ruleset scope as GetHouseItemPrices. Falls back to WebPrices when it holds
--- per-house sales data. Never falls back to regional desktop-app sales.
---@param houseKey string  "horde" | "alliance" | "neutral"
---@param itemId integer|string
---@return number|nil
function Bridge.GetHouseSalesPerDay(houseKey, itemId)
	local id = tonumber(itemId)
	if not id or id <= 0 then
		return nil
	end
	local sold = HousesFileSalesPerDay(houseKey, id)
	if sold then
		return sold
	end
	if Agio.WebPrices and type(Agio.WebPrices.ReadSalesPerDay) == "function" then
		return Agio.WebPrices.ReadSalesPerDay(houseKey, id)
	end
	return nil
end

--- Prices of an item in one house of the region: { lowest, typical, longTerm, recent, salesPerDay, listings, asOfDay, asOfHour }.
--- The own house is answered from the active pricebook row of the item; another house from the Agio Sync houses file, which
--- loads Agio_Houses on demand. The desktop-app data answers for the faction houses when Agio Sync does not. A field without a value is nil; asOfDay is the UTC day key of the row, or of the house's
--- as_of_date; asOfHour is the UTC hour key (unix seconds // 3600) of the row, nil in a file without the column. nil when
--- there is no such house or item, or the file is not for the active region and ruleset.
---@param houseKey string  "horde" | "alliance" | "neutral"
---@param itemKey string|number|table
---@return table|nil
function Bridge.GetHouseItemPrices(houseKey, itemKey)
	if IsOwnHouse(houseKey) then
		if Bridge.HasActivePricebook() then
			return ActiveHousePrices(itemKey) or HousesFileRow(houseKey, itemKey)
		end
		local web = Agio.WebPrices and Agio.WebPrices.ReadItem(houseKey, itemKey) or nil
		if web then
			return web
		end
		return ActiveHousePrices(itemKey) or HousesFileRow(houseKey, itemKey)
	end
	local key = NormalizeKey(itemKey)
	return HousesFileRow(houseKey, itemKey)
		or (Agio.WebPrices and Agio.WebPrices.ReadItem(houseKey, itemKey))
		or (key and ReadExternalOtherHouse(houseKey, key))
		or nil
end

--- Item ids that a house of the region carries: positive integers, ascending, deduplicated (the data keys may be numbers or
--- numeric strings). The own house lists the item rows of the active pricebook (the houses file when it has no row). Empty
--- when there is no such house, no data, or no houses file for the active region and ruleset. The returned table is cached
--- per house: callers must not modify it.
---@param houseKey string  "horde" | "alliance" | "neutral"
---@return integer[]
function Bridge.GetHouseItemIds(houseKey)
	if IsOwnHouse(houseKey) then
		local pb = GetPricebookData()
		local ids = pb and ItemIdsOf(pb.items and pb.items.data) or {}
		if #ids > 0 then
			return ids
		end
	end
	local book = HousesBookFor(houseKey, "item_ids")
	local house = book and book.houses[houseKey] or nil
	if type(house) == "table" and type(house.data) == "table" then
		return ItemIdsOf(house.data)
	end
	if Agio.WebPrices then
		return Agio.WebPrices.GetItemIds(houseKey)
	end
	return {}
end

--- Whether a web download file covers `houseKey` for the player's region and ruleset.
---@param houseKey string|nil
---@return boolean
function Bridge.HasWebHouse(houseKey)
	return Agio.WebPrices ~= nil and Agio.WebPrices.HasHouse(houseKey) == true
end

-- The desktop-app rows of a house with a price (the region's sales alone are no price), nil when the data does not have it.
---@param houseKey string
---@return table<string, table>|nil
local function ExternalHouseRows(houseKey)
	if IsOwnHouse(houseKey) then
		EnsureExternal()
		return extDownloadTime > 0 and extRows or nil
	end
	return (OtherHouseRows(houseKey))
end

--- Whether the desktop-app data has prices of a house.
---@param houseKey string
---@return boolean
function Bridge.HasExternalHouse(houseKey)
	local rows = ExternalHouseRows(houseKey)
	return rows ~= nil and next(rows) ~= nil
end

--- The item keys the desktop-app data has a price for in a house, sorted (empty when it does not have the house).
---@param houseKey string
---@return string[]
function Bridge.GetExternalHouseKeys(houseKey)
	local out = {}
	for key, row in pairs(ExternalHouseRows(houseKey) or {}) do
		if row.lowest or row.typical then
			out[#out + 1] = key
		end
	end
	table.sort(out)
	return out
end

--- The UTC day key of one house's as_of_date: the active pricebook's for the own house, the houses file's for another house.
--- nil when there is no such date, or the houses file is not for the active region and ruleset.
---@param houseKey string  "horde" | "alliance" | "neutral"
---@return number|nil
function Bridge.GetHouseAsOfDay(houseKey)
	if IsOwnHouse(houseKey) then
		local pb = GetPricebookData()
		local day = pb and DayKeyOfIso(pb.as_of_date) or nil
		if day then
			return day
		end
	end
	local book = HousesBookFor(houseKey, "as_of_day")
	local house = book and book.houses[houseKey] or nil
	if type(house) == "table" then
		return DayKeyOfIso(house.as_of_date)
	end
	return Agio.WebPrices and Agio.WebPrices.GetAsOfDay(houseKey) or nil
end

--- The UTC hour key (unix seconds // 3600) of the newest row of one house (the asOfHour column): the active pricebook's rows
--- for the own house, the houses file's for another house. nil when there is no such value, or the houses file is not for the
--- active region and ruleset. Cached per rows table: the rows are scanned once per loaded table.
---@param houseKey string  "horde" | "alliance" | "neutral"
---@return number|nil
function Bridge.GetHouseAsOfHour(houseKey)
	if IsOwnHouse(houseKey) then
		local pb = GetPricebookData()
		local idx = pb and GetPricebookColumns(pb) or nil
		local hour = pb and idx and pb.items and NewestHourOf(pb.items.data, idx.asOfHour) or nil
		if hour then
			return hour
		end
	end
	local book = HousesBookFor(houseKey, "as_of_hour")
	local house = book and book.houses[houseKey] or nil
	if type(house) == "table" then
		return NewestHourOf(house.data, HouseColumnIndex(house).asOfHour)
	end
	return Agio.WebPrices and Agio.WebPrices.GetAsOfHour(houseKey) or nil
end

-- ---------------------------------------------------------------------------
-- Agio Sync pricebook history on request (pricebook_history.lua, ns.PricebookHistory)
-- ---------------------------------------------------------------------------

-- Decoded points per item key, kept for the loaded history table (a new table resets it). `false` marks an item with
-- no history, so the decode is not repeated. `count` is how many items the table holds for the active series.
local historyCache = { tbl = nil, items = {}, count = nil, kept = 0 }
-- Items whose decoded points are kept at most: one takes about 12 KB, so the lists the player scrolls through must not keep them all.
local HISTORY_KEEP = 200

-- Keeps the decoded points of one item; a full cache starts again.
---@param key string
---@param points table|false
local function KeepHistory(key, points)
	if (historyCache.kept or 0) >= HISTORY_KEEP then
		historyCache.items, historyCache.kept = {}, 0
	end
	historyCache.items[key] = points
	historyCache.kept = (historyCache.kept or 0) + 1
end

---@return table|nil  the published pricebook history table (Agio_History), nil while that addon is not loaded
local function GetHistoryData()
	return Published("history")
end

-- Series id of the history header ('us.normal.horde'), the same form as Bridge.SeriesIdOf. The header's ruleset is already
-- the app's code, so Slug keeps it as it is. nil without a header.
---@param series table|nil  { region, ruleset, faction }
---@return string|nil
local function HeaderSeriesId(series)
	if type(series) ~= "table" or type(series.region) ~= "string" or type(series.ruleset) ~= "string"
		or type(series.faction) ~= "string" then
		return nil
	end
	return Slug(series.region) .. "." .. Slug(series.ruleset) .. "." .. Slug(series.faction)
end

-- The loaded history table when it is for the active series (its header names the house), else nil. A history of another
-- house is never read: the player's own house is the only one whose history is shown.
---@return table|nil
local function ActiveHistory()
	local hist = GetHistoryData()
	if not hist then
		return nil
	end
	local activeSeries = Bridge.GetActiveSeriesId()
	if activeSeries == nil then
		return nil
	end
	local fileSeries = HeaderSeriesId(hist.series)
	if fileSeries ~= activeSeries then
		if fileSeries ~= nil and not warnedHistoryScope then
			warnedHistoryScope = true
			Agio.Log("warn", "provider", "history.scope", "Pricebook history is of another region, ruleset or faction: not read", {
				fileSeries = fileSeries,
				activeSeries = activeSeries,
			})
		end
		return nil
	end
	return hist
end

-- One point of a packed string: "<key>,<lowest>,<typical>,<listings>". An empty field is no value; lowest and typical must
-- be above zero (0 is the no-value marker), listings is a count and 0 is a value. nil when the point has no value at all.
---@param text string
---@return table|nil  { key, lowest, typical, listings }
local function DecodePoint(text)
	local fields = {}
	for field in (text .. ","):gmatch("([^,]*),") do
		fields[#fields + 1] = field
	end
	if #fields ~= 4 then
		return nil
	end
	local key = tonumber(fields[1])
	if not key then
		return nil
	end
	local lowest = tonumber(fields[2])
	local typical = tonumber(fields[3])
	local listings = tonumber(fields[4])
	lowest = (lowest and lowest > 0) and lowest or nil
	typical = (typical and typical > 0) and typical or nil
	if not lowest and not typical and not listings then
		return nil
	end
	return { key = key, lowest = lowest, typical = typical, listings = listings }
end

-- Decodes "<hourly>|<daily>" into two lists sorted by key (ascending). nil when the text has no '|'.
---@param packed string
---@return table|nil  { hourly = {...}, daily = {...} }
local function DecodePacked(packed)
	local hourlyText, dailyText = packed:match("^([^|]*)|(.*)$")
	if not hourlyText then
		return nil
	end
	local out = { hourly = {}, daily = {} }
	for text in hourlyText:gmatch("[^;]+") do
		local p = DecodePoint(text)
		if p then
			out.hourly[#out.hourly + 1] = p
		end
	end
	for text in dailyText:gmatch("[^;]+") do
		local p = DecodePoint(text)
		if p then
			out.daily[#out.daily + 1] = p
		end
	end
	local function ByKey(a, b)
		return a.key < b.key
	end
	table.sort(out.hourly, ByKey)
	table.sort(out.daily, ByKey)
	return out
end

-- The decoded history of one item key ("i:<id>") of the active series, or nil when there is none. The points stay in memory for
-- the next reading, unless `once` is true: a pass over thousands of items must not keep the history of each.
---@param itemKey string
---@param once boolean|nil
---@return table|nil  { hourly = {...}, daily = {...} }
function Bridge.GetHistoryPoints(itemKey, once)
	local key = NormalizeKey(itemKey)
	if not key then
		return nil
	end
	local hist = ActiveHistory()
	if not hist then
		if Bridge.HasActivePricebook() or not Agio.WebPrices then
			return nil
		end
		local own = OwnHouseKey()
		local webTbl = own and Agio.WebPrices.GetHouse(own) or nil
		if not webTbl or type(webTbl.history) ~= "table" then
			return nil
		end
		if historyCache.tbl ~= webTbl then
			historyCache = { tbl = webTbl, items = {}, count = nil }
		end
		local cached = historyCache.items[key]
		if cached == nil then
			local idStr = key:match("^i:(%d+)")
			local packed = idStr and webTbl.history[tonumber(idStr)] or nil
			cached = (type(packed) == "string" and DecodePacked(packed)) or false
			if not once then
				KeepHistory(key, cached)
			end
		end
		return cached or nil
	end
	if historyCache.tbl ~= hist then
		historyCache = { tbl = hist, items = {}, count = nil }
	end
	local cached = historyCache.items[key]
	if cached == nil then
		local idStr = key:match("^i:(%d+)")
		local packed = idStr and type(hist.items) == "table" and hist.items[tonumber(idStr)] or nil
		cached = (type(packed) == "string" and DecodePacked(packed)) or false
		if not once then
			KeepHistory(key, cached)
		end
	end
	return cached or nil
end

-- Whether the pricebook history holds at least one item of the active series.
---@return boolean
function Bridge.HasHistory()
	local hist = ActiveHistory()
	if not hist or type(hist.items) ~= "table" then
		if not Bridge.HasActivePricebook() and Agio.WebPrices then
			local own = OwnHouseKey()
			return own ~= nil and Agio.WebPrices.HasHistory(own)
		end
		return false
	end
	if historyCache.tbl ~= hist then
		historyCache = { tbl = hist, items = {}, count = nil }
	end
	if historyCache.count == nil then
		local n = 0
		for _ in pairs(hist.items) do
			n = n + 1
		end
		historyCache.count = n
	end
	return historyCache.count > 0
end

--- True when history is served from a web download file (no Agio Sync history and no Agio Sync active pricebook).
---@return boolean
function Bridge.HasWebHistory()
	if ActiveHistory() ~= nil or Bridge.HasActivePricebook() or not Agio.WebPrices then
		return false
	end
	local own = OwnHouseKey()
	return own ~= nil and Agio.WebPrices.HasHistory(own)
end

-- Whether the active pricebook history covers every item of the series (no per-item request needed).
---@return boolean
function Bridge.IsHistoryAllItems()
	local hist = ActiveHistory()
	return hist ~= nil and hist.all_items == true
end

-- Version of the price data as the active scopes see it: it changes on every scope refresh and test reset, so a derived
-- value (the Top sellers ranking) can be cached per version.
---@return integer
function Bridge.GetDataVersion()
	return dataVersion
end

-- The last sorted list of the keys, with its set. A cache clear (a new scope, a publish) does not drop it: the next build
-- reads the keys again and merges only the new ones into it, so a build that adds keys does not sort the whole list.
local keyBase = nil ---@type { list: string[], set: table<string, boolean> }|nil
-- The normalized key of each raw pricebook key, kept across builds (a raw key always normalizes to the same string).
local normMemo = {} ---@type table<any, string|false>

-- Merges the sorted array `extra` into the sorted array `list` (both without duplicates, none in common).
local function MergeSorted(list, extra)
	local out, i, j = {}, 1, 1
	local n, m = #list, #extra
	while i <= n and j <= m do
		if list[i] < extra[j] then
			out[#out + 1] = list[i]
			i = i + 1
		else
			out[#out + 1] = extra[j]
			j = j + 1
		end
	end
	for k = i, n do out[#out + 1] = list[k] end
	for k = j, m do out[#out + 1] = extra[k] end
	return out
end

-- Returns a deduplicated, sorted array of all item keys ("i:<id>") of the pricebook.
-- The array is shared: the callers read it and do not change it.
---@return string[]
function Bridge.GetAllItemKeys()
	EnsureExternal()
	if allKeysCache then
		return allKeysCache
	end
	local base = keyBase
	local set, count, added = {}, 0, {}
	local function Memo(raw)
		local norm = normMemo[raw]
		if norm == nil then
			norm = NormalizeKey(raw) or false
			normMemo[raw] = norm
		end
		return norm or nil
	end
	local function Visit(norm)
		if norm and not set[norm] then
			set[norm] = true
			count = count + 1
			if not (base and base.set[norm]) then
				added[#added + 1] = norm
			end
		end
	end
	local pb = GetPricebookData()
	local pbData = pb and pb.items and pb.items.data
	if type(pbData) == "table" then
		for k in pairs(pbData) do
			Visit(Memo(k))
		end
	else
		local _, realmHouse = RealmOwnHouseBlock("item_keys")
		if realmHouse and type(realmHouse.data) == "table" then
			for k in pairs(realmHouse.data) do
				Visit(Memo(k))
			end
		elseif Agio.WebPrices then
			local own = OwnHouseKey()
			local webTbl = own and Agio.WebPrices.GetHouse(own) or nil
			if webTbl and type(webTbl.items) == "table" then
				for k in pairs(webTbl.items) do
					Visit(Memo(k))
				end
			end
		end
	end
	for norm in pairs(extRows) do
		Visit(norm)
	end
	local out
	if base and count - #added == #base.list then
		-- Every key of the last list is still here: the new ones are merged in, and the list is the same when none is new.
		table.sort(added)
		out = #added == 0 and base.list or MergeSorted(base.list, added)
	else
		-- A key was dropped (or there was no base): the list is sorted in full.
		out = {}
		for norm in pairs(set) do out[#out + 1] = norm end
		table.sort(out)
	end
	keyBase = { list = out, set = set }
	allKeysCache = out
	return out
end

-- Active realm and region scopes of the logged-in character, e.g. { realm = 'Normal-Horde', region = 'Forever-US' }.
-- A field is nil when that scope is unresolved; the whole result is nil when neither is.
---@return table|nil
function Bridge.GetActiveScopes()
	EnsureScopes()
	if not active.realm and not active.region then
		return nil
	end
	return { realm = active.realm, region = active.region }
end

-- Series id of the local price history for one realm scope and one region scope: 'region.ruleset.faction', in lower
-- case, the ruleset as the app's code ('us.normal.horde', 'us.roleplay_pvp.alliance', 'eu.pvp.horde').
-- The realm scope is '<Ruleset>-<Faction>' and the region scope 'Forever-<REGION>' or 'Forever-HC-<REGION>'.
-- nil when either scope is missing or does not have that shape.
---@param realmScope string|nil
---@param regionScope string|nil
---@return string|nil
function Bridge.SeriesIdOf(realmScope, regionScope)
	if type(realmScope) ~= "string" or type(regionScope) ~= "string" then
		return nil
	end
	local ruleset, faction = realmScope:match("^(.+)%-([^%-]+)$")
	local region = regionScope:match("^Forever%-HC%-(%u%u)$") or regionScope:match("^Forever%-(%u%u)$")
	if not ruleset or not faction or not region then
		return nil
	end
	local code = RulesetCode(ruleset)
	if not code then
		return nil
	end
	return Slug(region) .. "." .. code .. "." .. Slug(faction)
end

-- Series id of the active scopes (see SeriesIdOf). Every reader and writer of the local price history uses this
-- function: nil while the realm or the region is unresolved, and then nothing is recorded or read.
---@return string|nil
function Bridge.GetActiveSeriesId()
	EnsureScopes()
	return Bridge.SeriesIdOf(active.realm, active.region)
end

-- Rebuilds the active scopes now (login, or after the identity or the portal changed).
---@return table|nil active scopes, as GetActiveScopes
function Bridge.RefreshScopes()
	RefreshScopes()
	return Bridge.GetActiveScopes()
end

-- The pricebook as loaded: rows (items with data) and the download time of its client status.
---@return table
function Bridge.GetStats()
	EnsureScopes()
	local pb = GetPricebookData()
	local rows = pb and CountPricebookItems(pb) or 0
	if rows == 0 then
		local _, realmHouse = RealmOwnHouseBlock("stats")
		if realmHouse then
			rows = CountRealmHouseItems(realmHouse)
		end
	end
	local clientStatus = Bridge.GetClientStatus()
	local downloadTime = 0
	if clientStatus then
		downloadTime = tonumber(clientStatus.last_sync_unix) or tonumber(clientStatus.last_check_unix) or 0
	end
	local source = nil
	if rows > 0 then
		source = "provider"
	elseif Agio.WebPrices then
		local own = OwnHouseKey()
		if own and Agio.WebPrices.HasHouse(own) then
			rows = #Agio.WebPrices.GetItemIds(own)
			local hour = Agio.WebPrices.GetAsOfHour(own)
			if hour and downloadTime == 0 then
				downloadTime = hour * 3600
			end
			if rows > 0 then
				source = "web_prices"
			end
		end
	end
	return {
		rows = rows,
		downloadTime = downloadTime,
		source = source,
		scopes = Bridge.GetActiveScopes(),
		clientStatus = clientStatus,
	}
end

function Bridge.ResetForTests()
	historyCache = { tbl = nil, items = {}, count = nil }
	active = {}
	scopesDirty = true
	warnedUnresolved = false
	warnedActiveScope = false
	warnedHousesScope = false
	warnedHistoryScope = false
	realmsLoadAttempted = false
	realmSlot = nil
	realmBook = nil
	realmBookScope = nil
	realmHouseCache = { house = nil, cols = nil, count = nil }
	selectingRealm = false
	InvalidateScopeCache()
	allKeysCache = nil
	keyBase = nil
	extBlocks = {}
	extRows = {}
	extOther = nil
	extDownloadTime = 0
	if Agio.WebPrices and type(Agio.WebPrices.ResetForTests) == "function" then
		Agio.WebPrices.ResetForTests()
	end
	PackedRow.Clear()
	pricebookCache = { pb = nil, cols = nil, count = nil }
	bisCache = nil
	housesUnavailable = false
	dataVersion = dataVersion + 1
end

--- The tables this adapter holds, by name, for the memory report of the development QA tester (the report only reads them).
--- Read-only: the result is a new table, and only the entries that are tables are in it. The tables themselves are the
--- adapter's own; the caller must not write to them.
---@return table<string, table>
function Bridge.DebugTables()
	local out = {}
	local function Put(name, value)
		if type(value) == "table" then
			out[name] = value
		end
	end
	Put("pricebook_active", Published("active"))
	Put("pricebook_houses", Published("houses"))
	Put("pricebook_realms", realmBook)
	Put("pricebook_history", Published("history"))
	Put("pricebook_extras", Published("extras"))
	Put("pricebook_status", Published("status"))
	Put("cache_pricebook", pricebookCache)
	Put("cache_all_keys", allKeysCache)
	Put("external_app_rows", extRows)
	Put("cache_history", historyCache)
	Put("cache_house_columns", houseColumnsCache)
	Put("cache_house_newest_hour", houseNewestHourCache)
	Put("cache_house_item_ids", houseItemIdsCache)
	Put("cache_packed_rows", PackedRow.DebugTable())
	return out
end

-- A table published to the registry (Agio.Pricebook.Set) changes the item keys and the data version of the active scopes.
Agio.Events.On(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, function()
	allKeysCache = nil
	bisCache = nil
	historyCache = { tbl = nil, items = {}, count = nil }
	PackedRow.Clear()
	InvalidateScopeCache()
	dataVersion = dataVersion + 1
end)

-- The TOC key of the Arbitrage module: the core finds the module by its key in the catalog, not by its folder name.
local DEALS_KEY = "deals"

--- True when the Arbitrage module is installed and enabled (its house prices are the ones that need the other houses).
---@return boolean
local function DealsEnabled()
	local modules = Agio.Modules
	if not (modules and modules.Catalog and modules.Enabled) then
		return false
	end
	for _, entry in ipairs(modules.Catalog()) do
		if entry.key == DEALS_KEY then
			return modules.Enabled(entry.addon)
		end
	end
	return false
end

--- The login preload: the other houses are loaded 10 s after the player enters the world, once per session, when the
--- Arbitrage module is installed and enabled. Logged as a skip otherwise.
local function PreloadHouses()
	if not DealsEnabled() then
		Agio.Log("debug", "pricebook", "houses.preload.skip", "Other houses are not preloaded: the Arbitrage module is off")
		return
	end
	EnsureHouses("preload")
end

local function ScheduleHousesPreload()
	if preloadScheduled then
		return
	end
	preloadScheduled = true
	local timer = _G.C_Timer
	if type(timer) ~= "table" or type(timer.After) ~= "function" then
		Agio.Log("warn", "pricebook", "houses.preload.unavailable", "The client has no timer: the other houses load on first use")
		return
	end
	timer.After(HOUSES_PRELOAD_DELAY_S, function()
		Agio.SafeCall("pricebook", "houses.preload", PreloadHouses)
	end)
end

Bridge.InstallExternalAppHook()
if Agio.Events and Agio.Events.RegisterWoWEvent then
	-- The client's event listeners get the event name first, then the addon name (see Core/Events.lua).
	Agio.Events.RegisterWoWEvent("ADDON_LOADED", function(_, addonName)
		if addonName == EXT_ADDON_NAME then
			Bridge.InstallExternalAppHook()
		end
	end)
end

-- The identity and the portal are known after login: the active scopes are rebuilt then. The houses preload is armed on
-- the first entry into the world after login.
if Agio.OnReady then
	Agio.OnReady(function()
		Bridge.RefreshScopes()
		EnsureExternal()
		Agio.Events.RegisterWoWEvent("PLAYER_ENTERING_WORLD", function()
			ScheduleHousesPreload()
		end)
	end)
end
