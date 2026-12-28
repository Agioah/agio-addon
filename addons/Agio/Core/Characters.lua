local Agio = _G.Agio or {}
_G.Agio = Agio

local Characters = {}
Agio.Characters = Characters

local FACTION_MAP = {
	alliance = "Alliance",
	horde = "Horde",
	alianza = "Alliance",
	horda = "Horde",
}

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	return 0
end

local function IsSecret(val)
	return type(_G.issecretvalue) == "function" and _G.issecretvalue(val) == true
end

local function CleanString(val)
	if val == nil or IsSecret(val) or type(val) ~= "string" then
		return nil
	end
	local s = val:gsub("^%s+", ""):gsub("%s+$", "")
	if s == "" then
		return nil
	end
	return s
end

local function NormalizeFaction(val)
	local s = CleanString(val)
	if not s then
		return nil
	end
	return FACTION_MAP[s:lower()]
end

local VALID_RULESETS = {
	normal = true,
	pvp = true,
	roleplay = true,
	roleplay_pvp = true,
	hardcore = true,
}

---@param val any
---@return string|nil
local function CleanRuleset(val)
	local s = CleanString(val)
	if not s then
		return nil
	end
	local code = s:lower()
	return VALID_RULESETS[code] and code or nil
end

--- Reads the logged-in character's ruleset from the client's game rules (C_GameRules.IsGameRuleActive).
--- Returns one of "normal", "pvp", "roleplay", "roleplay_pvp", "hardcore", or nil + reason when unavailable or unknown.
--- Never guesses from the realm name.
---@return string|nil ruleset, string|nil reason
function Characters.ReadGameRuleset()
	local gameRules = _G.C_GameRules
	local gameRule = type(_G.Enum) == "table" and _G.Enum.GameRule or nil
	if type(gameRules) ~= "table" or type(gameRules.IsGameRuleActive) ~= "function"
		or type(gameRule) ~= "table" or gameRule.HardcoreRuleset == nil
		or gameRule.RPRuleset == nil or gameRule.PvPRuleset == nil then
		return nil, "rules_unavailable"
	end
	local function Active(ruleId)
		local ok, value = Agio.SafeCall("characters", "rules.active", gameRules.IsGameRuleActive, ruleId)
		if ok and not IsSecret(value) and type(value) == "boolean" then
			return value
		end
		return nil
	end
	local hardcore = Active(gameRule.HardcoreRuleset)
	local rp = Active(gameRule.RPRuleset)
	local pvp = Active(gameRule.PvPRuleset)
	if hardcore == nil or rp == nil or pvp == nil then
		return nil, "rules_unknown"
	end
	if hardcore then
		return "hardcore", nil
	end
	if rp and pvp then
		return "roleplay_pvp", nil
	end
	if rp then
		return "roleplay", nil
	end
	if pvp then
		return "pvp", nil
	end
	return "normal", nil
end

---@param realm string|nil
---@return string|nil
local function NormalizeRealmKey(realm)
	local r = CleanString(realm)
	if not r then
		return nil
	end
	local ruleset = r:match("Realm%s*%d+%s*(%a+)$")
	if ruleset then
		return ruleset:lower()
	end
	return r:gsub("%s+", ""):lower()
end
Characters.NormalizeRealmKey = NormalizeRealmKey

--- The whole ruleset of a Forever realm name: "Realm 3 Roleplay PvP" -> "Roleplay PvP". Unlike NormalizeRealmKey it
--- keeps every word, so "Roleplay PvP", "Roleplay" and "PvP" stay different. nil when nothing follows the realm number.
---@param realm string|nil
---@return string|nil
function Characters.RulesetOf(realm)
	local r = CleanString(realm)
	if not r then
		return nil
	end
	local rest = (r:gsub("^[Rr]ealm%s*%d+%s*", ""))
	return CleanString(rest)
end

local function MakeKey(name, realmKey)
	return tostring(name) .. "@" .. tostring(realmKey)
end

-- UTF-8/ASCII case and accent folding for character identity. It keeps the comparison local to the core
-- (no Mail dependency) and handles the accented names allowed by Forever.
local IDENTITY_FOLD = {
	["Á"] = "a", ["À"] = "a", ["Â"] = "a", ["Ä"] = "a", ["Ã"] = "a", ["Å"] = "a", ["Æ"] = "ae",
	["Ç"] = "c", ["É"] = "e", ["È"] = "e", ["Ê"] = "e", ["Ë"] = "e", ["Í"] = "i", ["Ì"] = "i",
	["Î"] = "i", ["Ï"] = "i", ["Ñ"] = "n", ["Ó"] = "o", ["Ò"] = "o", ["Ô"] = "o", ["Ö"] = "o",
	["Õ"] = "o", ["Ø"] = "o", ["Ú"] = "u", ["Ù"] = "u", ["Û"] = "u", ["Ü"] = "u", ["Ý"] = "y",
	["ß"] = "ss",
	["á"] = "a", ["à"] = "a", ["â"] = "a", ["ä"] = "a", ["ã"] = "a", ["å"] = "a", ["æ"] = "ae",
	["ç"] = "c", ["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e", ["í"] = "i", ["ì"] = "i",
	["î"] = "i", ["ï"] = "i", ["ñ"] = "n", ["ó"] = "o", ["ò"] = "o", ["ô"] = "o", ["ö"] = "o",
	["õ"] = "o", ["ø"] = "o", ["ú"] = "u", ["ù"] = "u", ["û"] = "u", ["ü"] = "u", ["ý"] = "y",
	["ÿ"] = "y",
}

--- Case/accent-folded identity key used for character comparisons.
---@param value any
---@return string|nil
local function FoldIdentity(value)
	local s = CleanString(value)
	if not s then
		return nil
	end
	s = s:lower()
	for from, to in pairs(IDENTITY_FOLD) do
		s = s:gsub(from, to)
	end
	return (s:gsub("%s+", " "))
end
Characters.FoldIdentity = FoldIdentity

---@param ch table|nil
---@return table<string, boolean>
local function NameCandidates(ch)
	local out = {}
	if type(ch) ~= "table" then
		return out
	end
	local function add(value)
		local key = FoldIdentity(value)
		if key and not out[key] then
			out[key] = true
		end
	end
	add(ch.name)
	add(ch.baseName)
	add(ch.fullName)
	if ch.baseName and ch.surname then
		add(ch.baseName .. " " .. ch.surname)
	elseif ch.name and ch.surname then
		add(ch.name .. " " .. ch.surname)
	end
	return out
end

--- True when two character-like tables share the same base or compound name. It never matches a
--- compound name against a different compound name, so similar surnames remain different characters.
---@param a table|nil
---@param b table|nil
---@return boolean
local function SameCharacterName(a, b)
	local left = NameCandidates(a)
	local right = NameCandidates(b)
	for key in pairs(left) do
		if right[key] then
			return true
		end
	end
	return false
end

local function EnsureStore()
	local db = Agio.Config.Store()
	if type(db.accountCharacters) ~= "table" then
		db.accountCharacters = {}
	end
	return db.accountCharacters
end

-- Characters the player deleted: remembered by lowercase name so they do not come back. Logging in with a character
-- of that name registers it again.
local function ForgottenSet()
	EnsureStore()
	if type(Agio.db.forgottenCharacters) ~= "table" then
		Agio.db.forgottenCharacters = {}
	end
	return Agio.db.forgottenCharacters
end

local function IsForgotten(name)
	local clean = CleanString(name)
	return clean ~= nil and ForgottenSet()[clean:lower()] == true
end

---@param name string
---@return boolean
function Characters.IsForgotten(name)
	return IsForgotten(name)
end

-- Realm keys that carry no information: the client (or an old list) reported a placeholder instead of the
-- real realm. A record under one of them is the same character as one under the real key.
local GENERIC_REALMS = { default = true, realm = true }
-- The realm key given to a character whose client read names no realm (see RegisterCurrent).
local PLACEHOLDER_REALM = "realm"
-- Emitted (Agio.Events) the first time the logged-in character is resolved in a session; the owned-stock capture retries
-- the reads it gave up on.
local RESOLVED_EVENT = "CHARACTER_RESOLVED"
-- Session state for the logs: the ambiguity warning is written once, the resolution once per resolved key.
local ambiguityWarned = false
local resolvedLoggedKey = nil

local function IsGenericRealm(realmKey)
	return realmKey == nil or GENERIC_REALMS[realmKey] == true
end

-- True when a realm key is only the character's surname. The Forever client returns the surname where other clients
-- return the realm (the second return of UnitName and UnitFullName), so a realm read from there is no realm at all.
-- The surname comes from the record, or from the last word of a compound name ("Ana Lopez" -> "lopez").
---@param realmKey string|nil
---@param name string|nil
---@param surname string|nil
---@return boolean
local function IsSurnameRealm(realmKey, name, surname)
	if IsGenericRealm(realmKey) then
		return false
	end
	if CleanString(surname) and NormalizeRealmKey(surname) == realmKey then
		return true
	end
	local last = CleanString(name) and CleanString(name):match("%s(%S+)$") or nil
	return last ~= nil and NormalizeRealmKey(last) == realmKey
end
Characters.IsSurnameRealm = IsSurnameRealm

-- A character is found by its GUID first (stable for the character's life), then by name and realm key; a name
-- match also counts when either side only has a placeholder realm.
local function FindExistingKey(store, name, realmKey, guid, surname, fullName)
	if guid then
		for k, rec in pairs(store) do
			if type(rec) == "table" and rec.guid == guid then
				return k
			end
		end
	end
	local exact = MakeKey(name, realmKey)
	if type(store[exact]) == "table" then
		return exact
	end
	local incoming = { name = name, surname = surname, fullName = fullName }
	for k, rec in pairs(store) do
		if type(rec) == "table" and SameCharacterName(incoming, rec) then
			if rec.realmKey == realmKey or IsGenericRealm(rec.realmKey) or IsGenericRealm(realmKey) then
				return k
			end
		end
	end
	return exact
end

-- Whether a registry record is the character logged in right now. A GUID decides when both sides have one;
-- otherwise the name must match exactly and no known field may contradict it (class, race, faction, a real
-- realm key), and a record with a higher level than the live character cannot be it (levels only go up).
local function IsSameCharacter(me, rec)
	if me.guid and rec.guid then
		return me.guid == rec.guid
	end
	if not me.name or type(rec.name) ~= "string" or not SameCharacterName(me, rec) then
		return false
	end
	local function differs(a, b)
		return a ~= nil and b ~= nil and a ~= b
	end
	if differs(me.class, rec.class) or differs(me.race, rec.race) or differs(me.faction, rec.faction) then
		return false
	end
	if not IsGenericRealm(me.realmKey) and not IsGenericRealm(rec.realmKey) and me.realmKey ~= rec.realmKey then
		return false
	end
	if me.level and rec.level and rec.level > me.level then
		return false
	end
	return true
end

local function CountSet(set)
	local n = 0
	for _ in pairs(set) do
		n = n + 1
	end
	return n
end

-- Chooses one record among several that are the same character by name (IsSameCharacter) when the live read has no
-- realm. Records that are indistinguishable (different known GUIDs, or different known classes) stay ambiguous.
-- Otherwise a record registered at a login (class and level known) beats a legacy one, then the most recent `seen`
-- wins; a tie at the top stays ambiguous.
---@param store table
---@param keys string[]  two or more registry keys
---@return string|nil key
---@return "found"|"ambiguous" status
---@return "recent"|nil how
local function PickAmongSame(store, keys)
	local guids, classes = {}, {}
	for _, k in ipairs(keys) do
		local rec = store[k]
		if rec.guid then guids[rec.guid] = true end
		if rec.class then classes[rec.class] = true end
	end
	if CountSet(guids) > 1 or CountSet(classes) > 1 then
		return nil, "ambiguous"
	end
	local best, bestLogged, bestSeen, tied = nil, -1, -1, false
	for _, k in ipairs(keys) do
		local rec = store[k]
		local logged = (rec.class and rec.level) and 1 or 0
		local seen = tonumber(rec.seen) or 0
		if logged > bestLogged or (logged == bestLogged and seen > bestSeen) then
			best, bestLogged, bestSeen, tied = k, logged, seen, false
		elseif logged == bestLogged and seen == bestSeen then
			tied = true
		end
	end
	if tied then
		return nil, "ambiguous"
	end
	return best, "found", "recent"
end

-- Registry key of a character whose live read gives a name (and maybe a GUID) but no realm, which is what the WoW:
-- Forever client reports on some sessions. A GUID match wins. Otherwise the record must be the same character by
-- IsSameCharacter: one such record is the character. Several: with the client's GUID they are told apart by
-- PickAmongSame; without it the result is "ambiguous" (no key is guessed) unless exactly one is a placeholder-realm record.
---@param store table
---@param me table  a live read: name, optional guid, class, race, faction, level
---@return string|nil key
---@return "found"|"none"|"ambiguous" status
---@return "guid"|"single"|"recent"|"placeholder"|nil how
local function MatchWithoutRealm(store, me)
	if me.guid then
		for k, rec in pairs(store) do
			if type(rec) == "table" and rec.guid == me.guid then
				return k, "found", "guid"
			end
		end
	end
	local same, placeholder = {}, {}
	for k, rec in pairs(store) do
		if type(rec) == "table" and CleanString(rec.name) and IsSameCharacter(me, rec) then
			same[#same + 1] = k
			if IsGenericRealm(rec.realmKey) then
				placeholder[#placeholder + 1] = k
			end
		end
	end
	if #same == 0 then
		return nil, "none"
	end
	if #same == 1 then
		return same[1], "found", "single"
	end
	if me.guid then
		return PickAmongSame(store, same)
	end
	-- Without a GUID the live read cannot tell the records apart (their realms are unknown): only a single record
	-- under the placeholder realm is taken.
	if #placeholder == 1 then
		return placeholder[1], "found", "placeholder"
	end
	return nil, "ambiguous"
end

-- Merges one character record into accountCharacters without overwriting newer timestamps
-- or losing known fields (faction, class, race, level, realm names, guid).
-- Record: { name, baseName, surname, fullName, realm, realmKey, normalizedRealm, guid, faction, class, race, sex, level, seen }.
-- storedKey (optional) is the registry key the record was matched to without a realm; it is used as is.
local function UpsertRecord(store, info, storedKey)
	if type(info) ~= "table" then
		return nil
	end
	local name = CleanString(info.name)
	local baseName = CleanString(info.baseName)
	local surname = CleanString(info.surname)
	local fullName = CleanString(info.fullName)
	local realm = CleanString(info.realm)
	local realmKey = CleanString(info.realmKey) or NormalizeRealmKey(realm)
	if not name or not realmKey then
		return nil
	end
	realmKey = realmKey:lower()
	-- A realm that is the surname (an old Forever read) is no realm: the record takes the placeholder realm.
	if IsSurnameRealm(realmKey, fullName or name, surname) then
		realmKey = PLACEHOLDER_REALM
		realm = nil
	end
	local guid = CleanString(info.guid)
	local normalizedRealm = CleanString(info.normalizedRealm)

	local key = storedKey
	if not (key and type(store[key]) == "table") then
		key = FindExistingKey(store, name, realmKey, guid, surname, fullName)
	end
	local rec = store[key]
	local incomingSeen = tonumber(info.seen) or 0
	local incomingFaction = NormalizeFaction(info.faction)
	local incomingClass = CleanString(info.class)
	local incomingRace = CleanString(info.race)
	local incomingSex = tonumber(info.sex)
	local incomingLevel = tonumber(info.level)
	if incomingLevel and incomingLevel <= 0 then
		incomingLevel = nil
	end
	local incomingRuleset = CleanRuleset(info.ruleset)

	if type(rec) ~= "table" then
		rec = {
			name = name,
			baseName = baseName,
			surname = surname,
			fullName = fullName,
			realm = realm or realmKey,
			realmKey = realmKey,
			normalizedRealm = normalizedRealm,
			guid = guid,
			faction = incomingFaction,
			class = incomingClass,
			race = incomingRace,
			sex = incomingSex,
			level = incomingLevel,
			ruleset = incomingRuleset,
			seen = incomingSeen,
		}
		store[key] = rec
		return rec
	end

	local existingSeen = tonumber(rec.seen) or 0
	local isNewer = incomingSeen >= existingSeen and incomingSeen > 0

	if isNewer then
		rec.name = name
		if baseName then rec.baseName = baseName end
		if surname then rec.surname = surname end
		if fullName then rec.fullName = fullName end
		if realm and (not IsGenericRealm(realmKey) or not CleanString(rec.realm)) then
			rec.realm = realm
		end
		rec.seen = incomingSeen
		if incomingFaction then rec.faction = incomingFaction end
		if incomingClass then rec.class = incomingClass end
		if incomingRace then rec.race = incomingRace end
		if incomingSex then rec.sex = incomingSex end
		if incomingLevel then rec.level = incomingLevel end
		if incomingRuleset then rec.ruleset = incomingRuleset end
	else
		if not CleanString(rec.realm) and realm then rec.realm = realm end
		if not rec.baseName and baseName then rec.baseName = baseName end
		if not rec.surname and surname then rec.surname = surname end
		if not rec.fullName and fullName then rec.fullName = fullName end
		if not rec.faction and incomingFaction then rec.faction = incomingFaction end
		if not rec.class and incomingClass then rec.class = incomingClass end
		if not rec.race and incomingRace then rec.race = incomingRace end
		if not rec.sex and incomingSex then rec.sex = incomingSex end
		if not rec.level and incomingLevel then rec.level = incomingLevel end
		if not CleanRuleset(rec.ruleset) and incomingRuleset then rec.ruleset = incomingRuleset end
		if existingSeen == 0 and incomingSeen > 0 then rec.seen = incomingSeen end
	end
	if guid then rec.guid = guid end
	if normalizedRealm then rec.normalizedRealm = normalizedRealm end
	-- A real realm key replaces a placeholder one, never the other way round.
	if IsGenericRealm(rec.realmKey) or not IsGenericRealm(realmKey) then
		rec.realmKey = realmKey
	end
	-- Re-key the record under its real realm (Name@realm) so the registry keeps one entry per character.
	local wanted = MakeKey(rec.name, rec.realmKey)
	if wanted ~= key and not IsGenericRealm(rec.realmKey) and type(store[wanted]) ~= "table" then
		store[wanted] = rec
		store[key] = nil
	end
	return rec
end

-- What the client says about the logged-in character right now: everything WoW asks to address mail and to
-- tell characters apart (name, realm, normalized realm, faction, class, race, sex, level, GUID).
local function ReadCurrentCharacter()
	local baseName, surname, realm, normalizedRealm, faction, class, race, sex, level, guid

	local function Call(label, fn, ...)
		if type(fn) ~= "function" then
			return nil
		end
		local res = { Agio.SafeCall("characters", label, fn, ...) }
		if res[1] then
			return res[2], res[3], res[4]
		end
		return nil
	end

	baseName, surname = Call("read.unitName", _G.UnitName, "player")
	baseName = CleanString(baseName)
	surname = CleanString(surname)
	realm = CleanString((Call("read.realmName", _G.GetRealmName)))
	normalizedRealm = CleanString((Call("read.normalizedRealm", _G.GetNormalizedRealmName)))
	-- On Forever UnitName's second return is the surname; on other clients it is the realm name.
	if surname and (surname == realm or surname == normalizedRealm) then
		surname = nil
	end
	guid = CleanString((Call("read.guid", _G.UnitGUID, "player")))
	local fullName = baseName
	if baseName and surname then
		fullName = baseName .. " " .. surname
	end
	-- The persisted registry key uses the full compound name ("Name Surname@realmKey").
	local name = fullName or baseName
	faction = NormalizeFaction((Call("read.faction", _G.UnitFactionGroup, "player")))
	local _, classFile = Call("read.class", _G.UnitClass, "player")
	class = CleanString(classFile)
	local _, raceFile = Call("read.race", _G.UnitRace, "player")
	race = CleanString(raceFile)
	local sexVal = Call("read.sex", _G.UnitSex, "player")
	if not IsSecret(sexVal) and type(sexVal) == "number" then
		sex = sexVal
	end
	local lvl = Call("read.level", _G.UnitLevel, "player")
	if not IsSecret(lvl) and type(lvl) == "number" and lvl > 0 then
		level = lvl
	end

	local realmKey = NormalizeRealmKey(realm)
	if IsSurnameRealm(realmKey, fullName, surname) then
		realm, realmKey = nil, nil
	end
	if IsGenericRealm(realmKey) then
		-- No usable realm from GetRealmName: the other client reads that name the realm too. UnitFullName's second
		-- return is the realm; GetPlayerInfoByGUID's seventh return is the realm of the player's GUID.
		local _, fullRealm = Call("read.fullName", _G.UnitFullName, "player")
		local guidRealm = nil
		if guid and type(_G.GetPlayerInfoByGUID) == "function" then
			local res = { Agio.SafeCall("characters", "read.playerInfo", _G.GetPlayerInfoByGUID, guid) }
			if res[1] then
				guidRealm = res[8]
			end
		end
		-- Indexed, not ipairs: a candidate may be nil. On Forever these reads give the surname, never the realm: a
		-- candidate that is the surname is skipped and the character keeps the placeholder realm.
		local candidates = { normalizedRealm, fullRealm, guidRealm }
		for i = 1, 3 do
			local candidate = candidates[i]
			local fromCandidate = NormalizeRealmKey(candidate)
			if not IsGenericRealm(fromCandidate) and not IsSurnameRealm(fromCandidate, fullName, surname) then
				realmKey = fromCandidate
				if not realm or IsGenericRealm(NormalizeRealmKey(realm)) then
					realm = CleanString(candidate)
				end
				break
			end
		end
	end

	local ruleset = Characters.ReadGameRuleset()

	return {
		name = name,
		baseName = baseName,
		surname = surname,
		fullName = fullName,
		realm = realm,
		realmKey = realmKey,
		normalizedRealm = normalizedRealm,
		faction = faction,
		class = class,
		race = race,
		sex = sex,
		level = level,
		guid = guid,
		ruleset = ruleset,
		seen = NowSec(),
	}
end

--- The logged-in character as the client reports it now, with the realm key kept in the registry when the
--- live read only gives a placeholder. This is the single read used by mailing and accounting.
---@return table { name, realm, realmKey, normalizedRealm, faction, class, race, sex, level, guid, seen }
function Characters.GetCurrent()
	local me = ReadCurrentCharacter()
	if me.name and IsGenericRealm(me.realmKey) then
		local store = EnsureStore()
		local key = MatchWithoutRealm(store, me)
		local rec = key and store[key]
		if type(rec) == "table" and not IsGenericRealm(rec.realmKey) then
			me.realmKey = rec.realmKey
			me.realm = me.realm or rec.realm
			me.normalizedRealm = me.normalizedRealm or rec.normalizedRealm
		end
	end
	return me
end

-- Registry key of the logged-in character as the last live read resolved it. The client reports the character only
-- until the next reload, so a later read that gives no name or realm falls back to it (Characters.GetCurrentKey).
local sessionKey = nil

--- Registry key of the logged-in character: the live read when the client gives a name and a realm, else the key
--- resolved earlier in this session. nil only when no read has ever resolved it.
---@return string|nil
function Characters.GetCurrentKey()
	local live = Characters.RegistryKey()
	if live then
		sessionKey = live
		return live
	end
	return sessionKey
end

--- Name of the Agio.Events message sent when the logged-in character is resolved for the first time in a session.
Characters.RESOLVED_EVENT = RESOLVED_EVENT

--- Forgets the session identity and the log state (tests).
function Characters.ResetSessionForTests()
	sessionKey = nil
	ambiguityWarned = false
	resolvedLoggedKey = nil
end

--- Which identity fields the client gave on the last read, as booleans only (no values): a diagnostic for the logs.
---@return table { name = boolean, realm = boolean, guid = boolean }
function Characters.IdentityProbe()
	local me = ReadCurrentCharacter()
	return { name = me.name ~= nil, realm = me.realmKey ~= nil, guid = me.guid ~= nil }
end

--- Registry key of a character record (the logged-in character when rec is nil): the key the registry stores it
--- under, found by GUID first, then by name and realm. A record without a realm key (the client gave none) gets the
--- one stored record that is the same character (see MatchWithoutRealm). nil while nothing matches it uniquely.
---@param rec table|nil
---@return string|nil
function Characters.RegistryKey(rec)
	local r = rec or Characters.GetCurrent()
	if type(r) ~= "table" or not CleanString(r.name) then
		return nil
	end
	local store = EnsureStore()
	if not CleanString(r.realmKey) then
		return (MatchWithoutRealm(store, r))
	end
	return FindExistingKey(store, r.name, r.realmKey, r.guid, r.surname, r.fullName)
end

-- ---------------------------------------------------------------------------
-- Character professions, skill/rank, cooldowns and the "follow" flag (owner decision 2026-12-17).
-- Stored in the current shape on the character record of accountCharacters (no migrations):
--   professions = { { slot, skillLine, name, skill, maxSkill }, ... }
--   professionsUpdatedAt = epoch seconds
--   cooldowns = { [skillLine] = { startedAt, readyAt, duration, recipeID?, name? } }
--   follow = boolean (the "Seguir" checkbox of Professions > Alts)
-- Captured on login (RegisterCurrent) and when the profession window opens (TRADE_SKILL_SHOW). The cooldowns are written by
-- Agio_Professions (Core/ProfessionCooldowns.lua) from the recipes of the open profession. A failed or unavailable client
-- read never wipes what is stored.
-- ---------------------------------------------------------------------------
Characters.PROFESSIONS_EVENT = "CHARACTER_PROFESSIONS_UPDATED"

---@param target string|table|nil
---@return table|nil record
---@return string|nil key
local function ResolveProfessionTarget(target)
	local store = EnsureStore()
	if target == nil then
		local key = Characters.GetCurrentKey()
		local rec = key and store[key]
		if type(rec) == "table" then
			return rec, key
		end
		return nil, nil
	end
	if type(target) == "string" then
		local rec = store[target]
		if type(rec) == "table" then
			return rec, target
		end
		local low = target:lower()
		for k, v in pairs(store) do
			if k:lower() == low and type(v) == "table" then
				return v, k
			end
		end
		return nil, nil
	end
	if type(target) == "table" then
		for k, v in pairs(store) do
			if v == target then
				return target, k
			end
		end
		if type(target.key) == "string" and type(store[target.key]) == "table" then
			return store[target.key], target.key
		end
		return target, type(target.key) == "string" and target.key or nil
	end
	return nil, nil
end

---@param target string|table|nil
---@return string|nil key
local function ProfessionKeyOf(target)
	local _, key = ResolveProfessionTarget(target)
	return key
end

---@param key string|nil
---@param reason string
local function NotifyProfessionsChanged(key, reason)
	if Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit(Characters.PROFESSIONS_EVENT, key, reason)
	end
end

---@param list any
---@return table[]|nil cleaned
local function CleanProfessions(list)
	if type(list) ~= "table" then
		return nil
	end
	local out = {}
	for i = 1, #list do
		local p = list[i]
		if type(p) == "table" then
			local name = CleanString(p.name)
			local skillLine = tonumber(p.skillLine) or tonumber(p.id)
			if name and skillLine and skillLine > 0 then
				local skill = tonumber(p.skill) or tonumber(p.rank) or 0
				local maxSkill = tonumber(p.maxSkill) or tonumber(p.maxRank) or 0
				out[#out + 1] = {
					slot = tonumber(p.slot),
					skillLine = skillLine,
					name = name,
					skill = skill > 0 and math.floor(skill) or 0,
					maxSkill = maxSkill > 0 and math.floor(maxSkill) or 375,
				}
			end
		end
	end
	return out
end

---@param rec table
---@param key string|nil
---@return table[]|nil captured
local function CaptureProfessionsInto(rec, key)
	local PS = Agio.PlayerSkills
	if type(rec) ~= "table" or type(PS) ~= "table" or type(PS.Professions) ~= "function" then
		return nil
	end
	local ok, list = Agio.SafeCall("characters", "professions.capture", PS.Professions)
	if not ok or type(list) ~= "table" then
		return nil
	end
	local clean = CleanProfessions(list)
	if not clean then
		return nil
	end
	rec.professions = clean
	rec.professionsUpdatedAt = NowSec()
	if key then
		NotifyProfessionsChanged(key, "capture")
	end
	return clean
end

--- The professions saved on a character record, or an empty list.
---@param target string|table|nil defaults to the current character
---@return table[]
function Characters.GetProfessions(target)
	local rec = ResolveProfessionTarget(target)
	if type(rec) ~= "table" or type(rec.professions) ~= "table" then
		return {}
	end
	return rec.professions
end

--- The professions, cooldowns, follow flag and capture time of a character (read-only view).
---@param target string|table|nil defaults to the current character
---@return table { professions, cooldowns, follow, updatedAt }
function Characters.GetProfessionData(target)
	local rec = ResolveProfessionTarget(target)
	if type(rec) ~= "table" then
		return { professions = {}, cooldowns = {}, follow = false }
	end
	return {
		professions = type(rec.professions) == "table" and rec.professions or {},
		cooldowns = type(rec.cooldowns) == "table" and rec.cooldowns or {},
		follow = rec.follow == true,
		updatedAt = tonumber(rec.professionsUpdatedAt) or 0,
	}
end

--- Reads the player's professions from the client and saves them on the character record. Login registers the
--- current character (RegisterCurrent calls this) and TRADE_SKILL_SHOW calls it with no target. Returns nil when the
--- client has no profession API or the read fails; the saved list is kept then.
---@param target string|table|nil defaults to the current character (registered first when needed)
---@return table[]|nil professions
function Characters.CaptureProfessions(target)
	if target == nil then
		local rec = Characters.RegisterCurrent()
		if type(rec) ~= "table" then
			return nil
		end
		-- RegisterCurrent already captures on login; capture again so a nil result reports a failed or absent client
		-- read and never returns a stale saved list as a fresh capture.
		return CaptureProfessionsInto(rec, sessionKey)
	end
	local rec, key = ResolveProfessionTarget(target)
	if type(rec) ~= "table" then
		return nil
	end
	local list = CaptureProfessionsInto(rec, key or ProfessionKeyOf(target))
	if list then
		Agio.Log("debug", "characters", "professions.capture", "Character professions captured", {
			professions = #list,
		})
	end
	return list
end

--- Saves a profession cooldown on a character record. info is a table { readyAt, startedAt?, duration?, recipeID?,
--- name? } in client epoch seconds, or a number readyAt. Returns false when the record or skill line is missing.
---@param target string|table|nil defaults to the current character
---@param skillLine number
---@param info table|number
---@return boolean saved
function Characters.SetProfessionCooldown(target, skillLine, info)
	local line = tonumber(skillLine)
	if not line or line <= 0 then
		return false
	end
	local rec, key = ResolveProfessionTarget(target)
	if type(rec) ~= "table" then
		return false
	end
	local now = NowSec()
	local entry = nil
	if type(info) == "number" then
		local readyAt = tonumber(info)
		if not readyAt then
			return false
		end
		entry = { startedAt = now, readyAt = readyAt, duration = math.max(0, readyAt - now) }
	elseif type(info) == "table" then
		local startedAt = tonumber(info.startedAt) or now
		local duration = math.max(0, tonumber(info.duration) or 0)
		local readyAt = tonumber(info.readyAt) or (startedAt + duration)
		if not readyAt then
			return false
		end
		entry = { startedAt = startedAt, readyAt = readyAt, duration = duration }
		if tonumber(info.recipeID) then
			entry.recipeID = tonumber(info.recipeID)
		end
		if type(info.name) == "string" and info.name ~= "" then
			entry.name = info.name
		end
	end
	if not entry then
		return false
	end
	if type(rec.cooldowns) ~= "table" then
		rec.cooldowns = {}
	end
	rec.cooldowns[line] = entry
	NotifyProfessionsChanged(key, "cooldown")
	return true
end

--- Removes the cooldown of a profession from a character record.
---@param target string|table|nil defaults to the current character
---@param skillLine number
---@return boolean removed
function Characters.ClearProfessionCooldown(target, skillLine)
	local line = tonumber(skillLine)
	local rec, key = ResolveProfessionTarget(target)
	if not line or type(rec) ~= "table" or type(rec.cooldowns) ~= "table" then
		return false
	end
	local removed = false
	if rec.cooldowns[line] ~= nil then
		rec.cooldowns[line] = nil
		removed = true
	end
	if rec.cooldowns[tostring(line)] ~= nil then
		rec.cooldowns[tostring(line)] = nil
		removed = true
	end
	if removed then
		NotifyProfessionsChanged(key, "cooldown")
	end
	return removed
end

--- The cooldown of a character's profession: nil when none; else { readyAt, startedAt, duration, remaining, ready }.
---@param target string|table|nil defaults to the current character
---@param skillLine number|nil nil reads the first active cooldown of the character
---@param now number|nil defaults to time()
---@return table|nil
function Characters.GetProfessionCooldown(target, skillLine, now)
	local rec = ResolveProfessionTarget(target)
	if type(rec) ~= "table" or type(rec.cooldowns) ~= "table" then
		return nil
	end
	local current = tonumber(now) or NowSec()
	local line = tonumber(skillLine)
	local entry = nil
	if line then
		entry = rec.cooldowns[line] or rec.cooldowns[tostring(line)]
	else
		for _, v in pairs(rec.cooldowns) do
			if type(v) == "table" then
				local r = tonumber(v.readyAt) or 0
				if not entry or r > (tonumber(entry.readyAt) or 0) then
					entry = v
				end
			end
		end
	end
	if type(entry) == "number" then
		entry = { readyAt = entry }
	end
	if type(entry) ~= "table" then
		return nil
	end
	local readyAt = tonumber(entry.readyAt) or 0
	local remaining = math.max(0, readyAt - current)
	return {
		readyAt = readyAt,
		startedAt = tonumber(entry.startedAt) or 0,
		duration = tonumber(entry.duration) or 0,
		remaining = remaining,
		ready = remaining <= 0,
		name = entry.name,
		recipeID = entry.recipeID,
	}
end

--- Seconds until a character's profession cooldown is ready (0 when ready or no cooldown is stored).
---@param target string|table|nil
---@param skillLine number|nil
---@param now number|nil
---@return number
function Characters.GetCooldownRemaining(target, skillLine, now)
	local cd = Characters.GetProfessionCooldown(target, skillLine, now)
	return cd and cd.remaining or 0
end

--- The "Seguir" flag (cooldown tracking) of a character.
---@param target string|table|nil defaults to the current character
---@return boolean
function Characters.GetFollow(target)
	local rec = ResolveProfessionTarget(target)
	return type(rec) == "table" and rec.follow == true
end

--- Writes the "Seguir" flag of a character.
---@param target string|table|nil defaults to the current character
---@param follow boolean
---@return boolean saved
function Characters.SetFollow(target, follow)
	local rec, key = ResolveProfessionTarget(target)
	if type(rec) ~= "table" then
		return false
	end
	rec.follow = follow == true
	NotifyProfessionsChanged(key, "follow")
	return true
end

--- Key of a character in the accounting stores: "Name-realmKey".
---@param rec table|nil  defaults to the current character
---@return string|nil
function Characters.AccountingKey(rec)
	local r = rec or Characters.GetCurrent()
	if type(r) ~= "table" or not CleanString(r.name) then
		return nil
	end
	return CleanString(r.name) .. "-" .. tostring(r.realmKey or "realm")
end

--- Canonical identity for a typed target or a character record. Accepts "Name", "Name-Realm" and
--- "Name - Realm" (the spaced separator), trims/collapses whitespace and folds case and accents.
---@param target string|table|nil
---@return table|nil { name, nameKey, realm, realmKey, faction, far, isAddress }
function Characters.NormalizeIdentity(target)
	local rec
	if type(target) == "table" then
		rec = {
			name = CleanString(target.name),
			realm = CleanString(target.realm),
			realmKey = CleanString(target.realmKey),
			faction = NormalizeFaction(target.faction),
			far = target.far == true,
			source = target.source,
			isAddress = false,
		}
		if not rec.name then
			return nil
		end
		if not rec.realm and not rec.realmKey and rec.name:find("%-", 1, true) then
			local parsed = Characters.NormalizeIdentity(rec.name)
			if parsed and parsed.realm then
				rec.name = parsed.name
				rec.realm = parsed.realm
				rec.realmKey = parsed.realmKey
			end
		end
	else
		local s = CleanString(target)
		if not s then
			return nil
		end
		local name, realm
		local a, b = s:match("^(.-)%s+%-%s+(.+)$")
		if a and CleanString(a) and CleanString(b) then
			name, realm = a, b
		else
			a, b = s:match("^(.-)%-(.+)$")
			if a and CleanString(a) and CleanString(b) then
				name, realm = a, b
			else
				name = s
			end
		end
		rec = {
			name = CleanString(name),
			realm = CleanString(realm),
			faction = nil,
			far = false,
			isAddress = true,
		}
		if rec.realm then
			rec.realmKey = NormalizeRealmKey(rec.realm)
		end
	end
	if not rec.name then
		return nil
	end
	rec.nameKey = FoldIdentity(rec.name)
	if rec.realm then
		rec.realmKey = rec.realmKey or NormalizeRealmKey(rec.realm)
	end
	return rec
end

--- True when the target is the connected character in any supported spelling: bare name, compound
--- Forever name, Name-Realm, Name - Realm, other case or surrounding/inner extra spaces.
---@param target string|table|nil
---@param me table|nil defaults to Characters.GetCurrent()
---@return boolean
function Characters.IsSelf(target, me)
	local parsed = Characters.NormalizeIdentity(target)
	if not parsed or not parsed.nameKey then
		return false
	end
	me = me or Characters.GetCurrent()
	if type(me) ~= "table" then
		return false
	end
	local names = { me.name, me.baseName, me.fullName }
	if me.baseName and me.surname then
		names[#names + 1] = me.baseName .. " " .. me.surname
	elseif me.name and me.surname then
		names[#names + 1] = me.name .. " " .. me.surname
	end
	local nameMatches = false
	for i = 1, #names do
		local key = FoldIdentity(names[i])
		if key and key == parsed.nameKey then
			nameMatches = true
			break
		end
	end
	if not nameMatches then
		return false
	end
	local targetRealm = parsed.realm or parsed.realmKey
	if not targetRealm then
		return true
	end
	local targetKey = parsed.realmKey or NormalizeRealmKey(targetRealm)
	local myKeys = {
		CleanString(me.realmKey),
		NormalizeRealmKey(me.realm),
		NormalizeRealmKey(me.normalizedRealm),
	}
	for i = 1, #myKeys do
		if myKeys[i] and targetKey and myKeys[i] == targetKey then
			return true
		end
	end
	if not targetKey then
		local targetRealmKey = FoldIdentity(targetRealm)
		for _, realm in ipairs({ me.realm, me.normalizedRealm }) do
			if targetRealmKey and FoldIdentity(realm) == targetRealmKey then
				return true
			end
		end
	end
	return false
end

--- Core mail-reachability rule: non-empty, not self, same faction and same/connected realm.
--- Strings are treated as typed mail addresses: a bare name implies the current realm; "Name-Realm"
--- is checked against the current/connected realm keys. Records without faction/realm are strict
--- unless opts.lenient is set (friends/guild read from the game).
---@param target string|table|nil
---@param opts table|nil { me, connected, lenient, allowUnknownFaction }
---@return boolean, string|nil reason "empty" | "self" | "region" | "faction" | "faction_unknown" | "realm" | "realm_unknown" | "no_data"
function Characters.CanMailTo(target, opts)
	opts = type(opts) == "table" and opts or {}
	local parsed = Characters.NormalizeIdentity(target)
	if not parsed then
		return false, "empty"
	end
	local me = opts.me or Characters.GetCurrent()
	if type(me) ~= "table" then
		return false, "no_data"
	end
	if parsed.far then
		return false, "region"
	end
	if Characters.IsSelf(parsed, me) then
		return false, "self"
	end
	local isAddress = parsed.isAddress == true
	if not isAddress then
		local myFaction = NormalizeFaction(me.faction)
		local otherFaction = NormalizeFaction(parsed.faction)
		if myFaction and otherFaction then
			if myFaction ~= otherFaction then
				return false, "faction"
			end
		elseif not opts.lenient and not opts.allowUnknownFaction then
			return false, "faction_unknown"
		end
	end
	local myKey = CleanString(me.realmKey) or NormalizeRealmKey(me.realm)
	local otherKey = parsed.realmKey
	if otherKey then
		if myKey and otherKey ~= myKey and not (opts.connected and opts.connected[otherKey]) then
			return false, "realm"
		end
		if not myKey and not opts.lenient then
			return false, "realm_unknown"
		end
	elseif not isAddress and not opts.lenient then
		return false, "realm_unknown"
	end
	return true
end

--- The recipient string the client expects for a character: the bare name on the same realm, "Name-Realm"
--- (normalized realm name, no spaces) on another one.
---@param rec table
---@return string|nil
function Characters.MailTarget(rec)
	if type(rec) ~= "table" or not CleanString(rec.name) then
		return nil
	end
	local mailName = CleanString(rec.fullName) or CleanString(rec.name)
	local me = Characters.GetCurrent()
	local sameRealm = (not me.realmKey) or IsGenericRealm(rec.realmKey) or rec.realmKey == me.realmKey
	if sameRealm then
		return mailName
	end
	local realm = CleanString(rec.normalizedRealm) or (CleanString(rec.realm) and rec.realm:gsub("%s+", "")) or nil
	if realm then
		return mailName .. "-" .. realm
	end
	return mailName
end

---@return table|nil
function Characters.RegisterCurrent()
	local store = EnsureStore()
	local me = ReadCurrentCharacter()
	if not me.name then
		Agio.Log("debug", "characters", "register.wait", "Current character not readable yet")
		return nil
	end
	local storedKey = nil
	if not me.realmKey then
		-- No realm from the client: the character is registered onto the stored record it is (see MatchWithoutRealm),
		-- which keeps that record's realm. With no match it is registered under the placeholder realm, which
		-- UpsertRecord replaces once a real realm is read.
		local key, status, how = MatchWithoutRealm(store, me)
		if status == "ambiguous" then
			if not ambiguityWarned then
				ambiguityWarned = true
				Agio.Log("warn", "characters", "register.ambiguous", "Current character has no realm and matches several records")
			end
			return nil
		end
		local stored = key and store[key]
		me.realmKey = (type(stored) == "table" and CleanString(stored.realmKey)) or PLACEHOLDER_REALM
		if key then
			storedKey = key
			if resolvedLoggedKey ~= key then
				resolvedLoggedKey = key
				Agio.Log("info", "characters", "register.resolved", "Current character resolved without a realm", { how = how })
			end
		end
	end
	ForgottenSet()[me.name:lower()] = nil
	local rec = UpsertRecord(store, me, storedKey)
	if rec and me.ruleset then
		rec.ruleset = me.ruleset
	end
	local wasResolved = sessionKey ~= nil
	sessionKey = Characters.RegistryKey(me) or sessionKey
	if rec then
		CaptureProfessionsInto(rec, sessionKey)
	end
	if not wasResolved and sessionKey and Agio.Events and Agio.Events.Emit then
		Agio.Events.Emit(RESOLVED_EVENT)
	end
	if rec then
		Agio.Log("debug", "characters", "register.ok", "Current character registered", {
			realmKey = rec.realmKey,
			faction = rec.faction,
			class = rec.class,
			level = rec.level,
			ruleset = rec.ruleset,
		})
	end
	return rec
end

---@param opts table|nil { sameRealm = boolean, sameFaction = boolean, excludeSelf = boolean, search = string }
---@return table[]
function Characters.GetAll(opts)
	local store = EnsureStore()
	local filter = type(opts) == "table" and opts or {}
	local me = (filter.sameRealm or filter.sameFaction or filter.excludeSelf) and ReadCurrentCharacter() or nil
	local myRealmKey = me and me.realmKey or nil
	local myFaction = me and me.faction or nil

	local search = CleanString(filter.search)
	local searchLow = search and search:lower() or nil

	local list = {}
	for key, rec in pairs(store) do
		if type(rec) == "table" and CleanString(rec.name) then
			local include = true

			-- The current character is left out strictly (see IsSameCharacter): GUID, or exact name with every
			-- known field agreeing. A character whose name merely looks similar is a real alt.
			if filter.excludeSelf and me and IsSameCharacter(me, rec) then
				include = false
			end
			if include and filter.sameRealm and myRealmKey and rec.realmKey ~= myRealmKey then
				include = false
			end
			if include and filter.sameFaction and myFaction and rec.faction ~= myFaction then
				include = false
			end
			if include and searchLow then
				local hay = (rec.name .. " " .. tostring(rec.realm or "")):lower()
				if not hay:find(searchLow, 1, true) then
					include = false
				end
			end

			if include then
				list[#list + 1] = {
					key = key,
					name = rec.name,
					baseName = rec.baseName,
					surname = rec.surname,
					fullName = rec.fullName,
					realm = rec.realm,
					realmKey = rec.realmKey,
					normalizedRealm = rec.normalizedRealm,
					guid = rec.guid,
					faction = rec.faction,
					class = rec.class,
					race = rec.race,
					sex = rec.sex,
					level = rec.level,
					ruleset = CleanRuleset(rec.ruleset),
					seen = rec.seen or 0,
					professions = rec.professions,
					professionsUpdatedAt = rec.professionsUpdatedAt,
					cooldowns = rec.cooldowns,
					follow = rec.follow == true,
				}
			end
		end
	end

	table.sort(list, function(a, b)
		if a.seen ~= b.seen then
			return a.seen > b.seen
		end
		return a.name:lower() < b.name:lower()
	end)

	return list
end

---@param opts table|nil
---@return table[]
function Characters.GetAlts(opts)
	local merged = {}
	if type(opts) == "table" then
		for k, v in pairs(opts) do
			merged[k] = v
		end
	end
	merged.excludeSelf = true
	if merged.mailEligible then
		merged.sameRealm = true
		merged.sameFaction = true
	end
	return Characters.GetAll(merged)
end

--- Forgets a deleted character: it leaves the registry, its accounting gold is dropped and it is remembered as
--- forgotten.
---@param key string  registry key of the character
---@return boolean removed
function Characters.Forget(key)
	local store = EnsureStore()
	local rec = store[key]
	if type(rec) ~= "table" then
		local low = tostring(key or ""):lower()
		for k, v in pairs(store) do
			if k:lower() == low then
				rec = v
				key = k
				break
			end
		end
	end
	if type(rec) ~= "table" or not CleanString(rec.name) then
		return false
	end
	local name = rec.name
	-- The accounting stores are keyed by the full "Name-realm" key: only that key drops this character's history.
	local accountingKey = Characters.AccountingKey(rec)
	Characters.Remove(key)
	ForgottenSet()[name:lower()] = true
	if accountingKey then
		Agio.Events.Emit(Agio.Contracts.EVENTS.CHARACTER_FORGOTTEN, accountingKey)
	end
	if Agio.Inventory and type(Agio.Inventory.ForgetCharacter) == "function" then
		Agio.SafeCall("characters", "forget.inventory", Agio.Inventory.ForgetCharacter, key)
	end
	Agio.Log("info", "characters", "forget", "Character forgotten", {
		hadAccounting = accountingKey ~= nil,
	})
	return true
end

---@param key string
---@return boolean
function Characters.Remove(key)
	local cleanKey = CleanString(key)
	if not cleanKey then
		return false
	end
	local store = EnsureStore()
	local removed = store[cleanKey]
	if not removed then
		local low = cleanKey:lower()
		for k, v in pairs(store) do
			if k:lower() == low then
				cleanKey = k
				removed = v
				break
			end
		end
	end
	if not removed then
		return false
	end
	store[cleanKey] = nil
	Agio.Log("info", "characters", "remove", "Character removed from account registry", { key = cleanKey })
	return true
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	for _, ev in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP", "PLAYER_LOGOUT" }) do
		Agio.Events.RegisterWoWEvent(ev, function()
			Agio.SafeCall("characters", "event." .. ev, Characters.RegisterCurrent)
		end)
	end
	-- The profession window opened: capture the current character's professions and skill/rank again.
	Agio.Events.RegisterWoWEvent("TRADE_SKILL_SHOW", function()
		Agio.SafeCall("characters", "event.TRADE_SKILL_SHOW", Characters.CaptureProfessions)
	end)
end

if Agio.OnReady then
	Agio.OnReady(function()
		Agio.SafeCall("characters", "ready", function()
			Characters.RegisterCurrent()
		end)
	end)
end

return Characters
