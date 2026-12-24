-- WoW side of the Mail recipients: registers every character that logs in with Agio, reads the friends
-- and guild members when the picker opens, and keeps the recent recipients.
-- The rules (who can mail whom, ordering, matching) are in Modules/MailRecipients.lua.
-- Every client call goes through CallApi (pcall, logged on failure). Friend data is only read: its tables are
-- never written, because writing to the friends list taints Battle.net whispers (wow-forever-kb, taint #24).

local Agio = _G.Agio or {}
_G.Agio = Agio
Agio.MODULES = Agio.MODULES or {}

local Contacts = {}
Agio.MODULES.MailContacts = Contacts

local FRIEND_CACHE_MAX = 80
local GUILD_REQUEST_COOLDOWN_SEC = 60
local INGAME_CACHE_PREFIX = "friend:"

local listener = nil        -- set while the picker is open: called when the social lists change
local snapshot = nil        -- last ReadSocial result
local lastGuildRequestAt = nil
local connectedCache = nil  -- { realmKey, list } for this session

local function Rec()
	return Agio.MODULES.MailRecipients
end

local function Global(name)
	local fn = _G[name]
	if type(fn) == "function" then
		return fn
	end
	return nil
end

-- Resolves "C_FriendList.GetNumFriends" style paths against the client globals.
local function PathFunction(path)
	local obj = _G
	for part in path:gmatch("[^%.]+") do
		if type(obj) ~= "table" then
			return nil
		end
		obj = obj[part]
	end
	if type(obj) == "function" then
		return obj
	end
	return nil
end

---@param path string
---@return unknown[]|nil
-- Calls a client API through pcall. Returns the results as a table (r[1] is the first result), or nil when the
-- API is missing or fails. A failure is logged, never swallowed silently.
local function CallApi(path, ...)
	local fn = PathFunction(path)
	if not fn then
		return nil
	end
	local res = { pcall(fn, ...) }
	if not res[1] then
		Agio.Log("warn", "mail", "contacts.api", "Client call failed", { api = path, err = tostring(res[2]) })
		return nil
	end
	table.remove(res, 1)
	return res
end

local function IsSecret(v)
	local check = Global("issecretvalue")
	return check ~= nil and check(v) == true
end

-- A value the addon may read and keep: a plain string, number or boolean. Secret values and anything else give nil.
local function Plain(v)
	if v == nil or IsSecret(v) then
		return nil
	end
	local t = type(v)
	if t == "string" or t == "number" or t == "boolean" then
		return v
	end
	return nil
end

local function PlainList(list)
	local out = {}
	if type(list) ~= "table" then
		return out
	end
	for i = 1, #list do
		local v = Plain(list[i])
		if v then
			out[#out + 1] = v
		end
	end
	return out
end

local function Now()
	local t = Global("time")
	return t and t() or 0
end

local function Clock()
	local g = Global("GetTime")
	return g and g() or 0
end

-- Milliseconds since t0 (a Clock() reading), for the log's duration field.
local function ElapsedMs(t0)
	return math.max(0, (Clock() - t0) * 1000)
end

local function CountTable(t)
	local n = 0
	for _ in pairs(t or {}) do
		n = n + 1
	end
	return n
end

-- The recents and the friend cache live in AgioDB (Agio.db). Known characters, favorites and hidden
-- contacts belong to the core (Agio.Characters).
local function EnsureDB()
	local db = Agio.Config.Store()
	if type(db.mailRecents) ~= "table" then
		db.mailRecents = {}
	end
	if type(db.mailFriendChars) ~= "table" then
		db.mailFriendChars = {}
	end
	if type(db.mailFavorites) ~= "table" then
		db.mailFavorites = {}
	end
	if type(db.mailHiddenContacts) ~= "table" then
		db.mailHiddenContacts = {}
	end
	return db
end
Contacts.EnsureDB = EnsureDB

local function ClassFileFromLocalized(localized)
	local name = Plain(localized)
	if not name then
		return nil
	end
	for _, tableName in ipairs({ "LOCALIZED_CLASS_NAMES_MALE", "LOCALIZED_CLASS_NAMES_FEMALE" }) do
		local names = _G[tableName]
		if type(names) == "table" then
			for file, loc in pairs(names) do
				if loc == name then
					return file
				end
			end
		end
	end
	return nil
end

local function ClassFile(classID, localized)
	if classID then
		local r = CallApi("C_CreatureInfo.GetClassInfo", classID)
		local info = r and r[1]
		if type(info) == "table" and Plain(info.classFile) then
			return info.classFile
		end
	end
	return ClassFileFromLocalized(localized)
end

-- This character as the game reports it now. Fields the game withholds come back nil.
---@return table { name, realm, realmKey, faction, class, level }
function Contacts.ReadMe()
	-- One read of the client for the whole addon: the core registry (Agio.Characters).
	local core = Agio.Characters
	if core and type(core.GetCurrent) == "function" then
		local ok, me = Agio.SafeCall("mail", "contacts.readme.core", core.GetCurrent)
		if ok and type(me) == "table" then
			return {
				name = me.name,
				baseName = me.baseName,
				surname = me.surname,
				fullName = me.fullName,
				realm = me.realm,
				realmKey = me.realmKey,
				faction = Rec().NormalizeFaction(me.faction),
				class = me.class,
				level = me.level,
			}
		end
	end
	return {}
end

-- Realm keys reachable from this character: its own, plus the connected realms where the game lists them.
-- A WoW Forever ruleset realm has only its own key (mail never crosses rulesets there).
local function ConnectedFor(me)
	if not me.realmKey then
		return {}
	end
	if Rec().IsRulesetRealm(me.realm) then
		return { [me.realmKey] = true }
	end
	if not (connectedCache and connectedCache.realmKey == me.realmKey) then
		local r = CallApi("C_AutoComplete.GetAutoCompleteRealms")
		connectedCache = { realmKey = me.realmKey, list = PlainList(r and r[1]) }
	end
	return Rec().ConnectedKeys(me.realmKey, connectedCache.list)
end

local function MeRecord()
	return Contacts.ReadMe()
end

local function Chars()
	return Agio.Characters
end

-- Registers this character in the core registry (Agio.Characters). Safe to call at any time: a character the
-- game cannot read yet is skipped by the core and logged there.
---@param reason string  what triggered it (login, entering world, level up, ready)
---@return table|nil record
function Contacts.RegisterSelf(reason)
	local core = Chars()
	if not (core and type(core.RegisterCurrent) == "function") then
		return nil
	end
	local ok, rec = Agio.SafeCall("mail", "contacts.register.core", core.RegisterCurrent)
	if ok and rec then
		Agio.Log("debug", "mail", "contacts.register", "Character registered", { reason = reason })
		return rec
	end
	return nil
end

-- Every other character of the account, most recently played first (the core decides who is known).
---@return table[]
function Contacts.Alts()
	local core = Chars()
	if not (core and type(core.GetAlts) == "function") then
		return {}
	end
	local ok, list = Agio.SafeCall("mail", "contacts.alts", core.GetAlts, {})
	if not ok or type(list) ~= "table" then
		return {}
	end
	for i = 1, #list do
		list[i].source = "alt"
	end
	return list
end
Contacts.GetAlts = Contacts.Alts

local function WowClientToken()
	return Plain(_G.BNET_CLIENT_WOW) or "WoW"
end

local function IsInGameCacheKey(key)
	return type(key) == "string" and key:sub(1, #INGAME_CACHE_PREFIX) == INGAME_CACHE_PREFIX
end

local function PruneFriendCache(cache)
	local size = CountTable(cache)
	if size <= FRIEND_CACHE_MAX then
		return
	end
	local keys = {}
	for key in pairs(cache) do
		keys[#keys + 1] = key
	end
	table.sort(keys, function(a, b)
		local sa = type(cache[a]) == "table" and (cache[a].seen or 0) or 0
		local sb = type(cache[b]) == "table" and (cache[b].seen or 0) or 0
		return sa > sb
	end)
	for i = FRIEND_CACHE_MAX + 1, #keys do
		cache[keys[i]] = nil
	end
end

-- Converts a modern Battle.net gameAccountInfo table to a MailRecipients friend record.
local function BnetGameAccountToChar(ga, now)
	if type(ga) ~= "table" or Plain(ga.isOnline) ~= true then
		return nil
	end
	local client = Plain(ga.clientProgram)
	if client ~= WowClientToken() and client ~= "WoW" then
		return nil
	end
	local name = Plain(ga.characterName)
	if not name then
		return nil
	end
	local projectID = Plain(ga.wowProjectID)
	local wantProject = _G.WOW_PROJECT_ID
	if projectID and type(wantProject) == "number" and projectID ~= wantProject then
		return nil
	end
	local realm = Plain(ga.realmName)
	return {
		name = name,
		class = ClassFile(Plain(ga.classID), Plain(ga.className)),
		level = Plain(ga.characterLevel),
		faction = Rec().NormalizeFaction(Plain(ga.factionName)),
		realm = realm,
		realmKey = Rec().RealmKey(realm),
		far = (Plain(ga.isInCurrentRegion) == false) or nil,
		online = true,
		seen = now,
		source = "bnet",
	}
end

-- Modern Battle.net friend read (C_BattleNet.GetFriendAccountInfo + GetFriendNumGameAccounts/GetFriendGameAccountInfo).
local function ReadModernBnetFriend(index, now)
	local r = CallApi("C_BattleNet.GetFriendAccountInfo", index)
	local acc = r and r[1]
	if type(acc) ~= "table" then
		return nil, nil
	end
	local key = Plain(acc.bnetAccountID) or Plain(acc.battleTag)
	if not key then
		return nil, nil
	end

	local char = BnetGameAccountToChar(acc.gameAccountInfo, now)
	if char then
		return key, char
	end

	local numR = CallApi("C_BattleNet.GetFriendNumGameAccounts", index)
	local numGA = numR and tonumber(Plain(numR[1])) or 0
	for g = 1, numGA do
		local gaR = CallApi("C_BattleNet.GetFriendGameAccountInfo", index, g)
		char = BnetGameAccountToChar(gaR and gaR[1], now)
		if char then
			return key, char
		end
	end
	return key, nil
end

-- Legacy Battle.net friend read (BNGetFriendInfo + BNGetFriendGameAccountInfo / BNGetGameAccountInfo).
local function LegacyGameAccountToChar(r, now)
	if type(r) ~= "table" then
		return nil
	end
	-- BNGetFriendGameAccountInfo / BNGetGameAccountInfo:
	-- 1:hasFocus, 2:characterName, 3:client, 4:realmName, 5:realmID, 6:faction, 7:race, 8:class, 9:guild, 10:zoneName, 11:level
	local name = Plain(r[2])
	local client = Plain(r[3])
	if not name or (client ~= WowClientToken() and client ~= "WoW") then
		return nil
	end
	local realm = Plain(r[4])
	return {
		name = name,
		class = ClassFileFromLocalized(r[8]),
		level = tonumber(Plain(r[11])),
		faction = Rec().NormalizeFaction(Plain(r[6])),
		realm = realm,
		realmKey = Rec().RealmKey(realm),
		online = true,
		seen = now,
		source = "bnet",
	}
end

local function ReadLegacyBnetFriend(index, now)
	local r = CallApi("BNGetFriendInfo", index)
	if not r then
		return nil, nil
	end
	-- 1:bnetIDAccount, 2:accountName, 3:battleTag, 4:isBattleTagPresence, 5:characterName, 6:bnetIDGameAccount, 7:client, 8:isOnline
	local key = Plain(r[1]) or Plain(r[3])
	if not key then
		return nil, nil
	end
	local isOnline = Plain(r[8]) == true
	if not isOnline then
		return key, nil
	end

	local numR = CallApi("BNGetNumFriendGameAccounts", index)
	local numGA = numR and tonumber(Plain(numR[1])) or 0
	for g = 1, numGA do
		local gaR = CallApi("BNGetFriendGameAccountInfo", index, g)
		local char = LegacyGameAccountToChar(gaR, now)
		if char then
			return key, char
		end
	end

	local gameAccountID = Plain(r[6])
	if gameAccountID then
		local gaR = CallApi("BNGetGameAccountInfo", gameAccountID)
		local char = LegacyGameAccountToChar(gaR, now)
		if char then
			return key, char
		end
	end

	local charName = Plain(r[5])
	local client = Plain(r[7])
	if charName and (client == WowClientToken() or client == "WoW") then
		return key, {
			name = charName,
			online = true,
			seen = now,
			source = "bnet",
		}
	end
	return key, nil
end

local function ReadInGameFriends(db, now, friends)
	local liveInGameKeys = {}
	local count = 0

	if PathFunction("C_FriendList.GetNumFriends") and PathFunction("C_FriendList.GetFriendInfoByIndex") then
		local inGameR = CallApi("C_FriendList.GetNumFriends")
		count = inGameR and tonumber(Plain(inGameR[1])) or 0
		for i = 1, count do
			local r = CallApi("C_FriendList.GetFriendInfoByIndex", i)
			local info = r and r[1]
			local name = type(info) == "table" and Plain(info.name) or nil
			if name then
				---@cast info FriendInfo -- a name is read only from a table
				local online = Plain(info.connected) == true
				local entry = {
					name = name,
					class = ClassFileFromLocalized(info.className),
					level = tonumber(Plain(info.level)),
					online = online,
					seen = online and now or 0,
					source = "friend",
				}
				friends[#friends + 1] = entry
				local cKey = INGAME_CACHE_PREFIX .. Rec().Fold(name)
				liveInGameKeys[cKey] = true
				db.mailFriendChars[cKey] = entry
			end
		end
	elseif PathFunction("GetNumFriends") and PathFunction("GetFriendInfo") then
		local inGameR = CallApi("GetNumFriends")
		count = inGameR and tonumber(Plain(inGameR[1])) or 0
		for i = 1, count do
			local r = CallApi("GetFriendInfo", i)
			-- 1:name, 2:level, 3:class, 4:area, 5:connected
			local name = r and Plain(r[1]) or nil
			if name then
				---@cast r -nil -- a name is read only from the result list
				local connected = Plain(r[5])
				local online = (connected == true or connected == 1)
				local entry = {
					name = name,
					class = ClassFileFromLocalized(r[3]),
					level = tonumber(Plain(r[2])),
					online = online,
					seen = online and now or 0,
					source = "friend",
				}
				friends[#friends + 1] = entry
				local cKey = INGAME_CACHE_PREFIX .. Rec().Fold(name)
				liveInGameKeys[cKey] = true
				db.mailFriendChars[cKey] = entry
			end
		end
	end

	if count > 0 then
		for key in pairs(db.mailFriendChars) do
			if IsInGameCacheKey(key) and not liveInGameKeys[key] then
				db.mailFriendChars[key] = nil
			end
		end
	end
end

-- In-game friends and Battle.net friends' WoW characters. A Battle.net friend's character stays listed, offline,
-- from the last time it was seen online (db.mailFriendChars, pruned when the friend is gone).
local function ReadFriends(db, now)
	local friends = {}

	local bnR = CallApi("BNGetNumFriends")
	local bnCount = bnR and tonumber(Plain(bnR[1])) or 0
	local hasModernBnet = PathFunction("C_BattleNet.GetFriendAccountInfo") ~= nil
	local hasLegacyBnet = PathFunction("BNGetFriendInfo") ~= nil
	local liveBnetKeys = {}

	for i = 1, bnCount do
		local key, char
		if hasModernBnet then
			key, char = ReadModernBnetFriend(i, now)
		elseif hasLegacyBnet then
			key, char = ReadLegacyBnetFriend(i, now)
		end
		if key then
			liveBnetKeys[key] = true
			if char then
				db.mailFriendChars[key] = char
				friends[#friends + 1] = char
			elseif type(db.mailFriendChars[key]) == "table" then
				-- A disconnected Battle.net friend shows only the name kept from the last sighting: no class, level,
				-- faction or realm cached from another session.
				local cached = db.mailFriendChars[key]
				friends[#friends + 1] = {
					name = cached.name, online = false, seen = cached.seen, source = "bnet",
				}
			end
		end
	end
	if bnCount > 0 then
		for key in pairs(db.mailFriendChars) do
			if not IsInGameCacheKey(key) and not liveBnetKeys[key] then
				db.mailFriendChars[key] = nil
			end
		end
	end

	ReadInGameFriends(db, now, friends)
	PruneFriendCache(db.mailFriendChars)
	return friends
end

-- Online guild members other than this character. A cross-realm name is shortened for mail where the game can.
local function ReadGuild(me, now)
	local inGuildR = CallApi("IsInGuild")
	if not (inGuildR and inGuildR[1] == true) then
		return {}
	end
	local countR = CallApi("GetNumGuildMembers")
	local count = countR and tonumber(Plain(countR[1])) or 0
	local meKey = me.name and Rec().Fold(me.name) or nil
	local out = {}
	for i = 1, count do
		local r = CallApi("GetGuildRosterInfo", i)
		if r then
			-- Standard WoW API: 1:name, 4:level, 5:classDisplayName, 9:isOnline, 10:status, 11:classFileName
			local name = Plain(r[1])
			local rawOnline = Plain(r[9])
			local online = (rawOnline == true or rawOnline == 1)
			if not online and rawOnline == nil then
				online = (Plain(r[10]) == true)
			end
			if name and online and (not meKey or Rec().Fold(name) ~= meKey) then
				local amb = CallApi("Ambiguate", name, "mail")
				local rawClass = Plain(r[11])
				local classFile = (type(rawClass) == "string" and rawClass:match("^[A-Z]+$")) and rawClass
					or ClassFileFromLocalized(r[5])
					or Plain(r[12])
				local level = tonumber(Plain(r[4])) or tonumber(Plain(r[5]))
				out[#out + 1] = {
					name = (amb and Plain(amb[1])) or name,
					class = classFile,
					level = level,
					faction = me.faction,
					online = true,
					seen = now,
					source = "guild",
				}
			end
		end
	end
	return out
end

-- Asks the game for fresh friend and guild lists. Only called when the picker opens (or its lists change).
function Contacts.RequestSocial()
	if PathFunction("C_FriendList.ShowFriends") then
		CallApi("C_FriendList.ShowFriends")
	elseif PathFunction("ShowFriends") then
		CallApi("ShowFriends")
	end
	local now = Now()
	local inGuildR = CallApi("IsInGuild")
	if inGuildR and inGuildR[1] == true then
		if not lastGuildRequestAt or now - lastGuildRequestAt >= GUILD_REQUEST_COOLDOWN_SEC then
			lastGuildRequestAt = now
			if PathFunction("C_GuildInfo.GuildRoster") then
				CallApi("C_GuildInfo.GuildRoster")
			else
				CallApi("GuildRoster")
			end
		end
	end
end

-- Reads everything the recipient pickers show and keeps it as the snapshot used by the autocomplete.
---@return table snapshot { at, alts, friends, guild, known }
function Contacts.ReadSocial()
	local t0 = Clock()
	local db = EnsureDB()
	local me = MeRecord()
	local now = Now()
	local connected = ConnectedFor(me)
	local friendsRaw = ReadFriends(db, now)
	local guildRaw = ReadGuild(me, now)

	local known = {}
	local function remember(list)
		for i = 1, #list do
			local it = list[i]
			local key = it.name and Rec().Fold(it.name)
			if key and not known[key] then
				known[key] = { class = it.class, level = it.level, online = it.online == true }
			end
		end
	end
	local alts = {}
	local rawAlts = Contacts.Alts()
	for i = 1, #rawAlts do
		local alt = rawAlts[i]
		if Rec().CanMail(me, alt, { connected = connected, lenient = true }) then
			alts[#alts + 1] = alt
		end
	end
	remember(alts)
	local friends = Rec().Friends(friendsRaw, me, { connected = connected })
	remember(friends)
	local guild = Rec().OnlineGuild(guildRaw, me)
	remember(guild)

	snapshot = { at = now, alts = alts, friends = friends, guild = guild, known = known }
	Agio.Log("debug", "mail", "contacts.read", "Friends and guild read for mail", {
		alts = #alts,
		friends = #friends,
		guild = #guild,
	}, ElapsedMs(t0))
	return snapshot
end

-- Favorite and hidden contacts: player data kept by folded name (not preferences).
---@return table<string, boolean>
function Contacts.FavoriteSet()
	return EnsureDB().mailFavorites
end

---@return table<string, boolean>
function Contacts.HiddenSet()
	return EnsureDB().mailHiddenContacts
end

---@param name string
---@return boolean now  true when the name is a favorite after the toggle
function Contacts.ToggleFavorite(name)
	local k = Rec().Fold(name)
	if k == "" then
		return false
	end
	local set = EnsureDB().mailFavorites
	if set[k] then
		set[k] = nil
	else
		set[k] = true
	end
	return set[k] == true
end

---@param name string
---@return boolean now  true when the name is hidden after the toggle
function Contacts.ToggleHidden(name)
	local k = Rec().Fold(name)
	if k == "" then
		return false
	end
	local set = EnsureDB().mailHiddenContacts
	if set[k] then
		set[k] = nil
	else
		set[k] = true
	end
	return set[k] == true
end

-- The last snapshot, reading one first when there is none yet.
function Contacts.Snapshot()
	return snapshot or Contacts.ReadSocial()
end

---@return table[]
function Contacts.GetFriends()
	local snap = Contacts.Snapshot()
	return snap and snap.friends or {}
end

---@return table[]
function Contacts.GetOnlineGuild()
	local snap = Contacts.Snapshot()
	return snap and snap.guild or {}
end

-- The recent recipients (names the player actually mailed successfully), most recent first.
-- The connected character is dropped even if an old SavedVariables entry contains it.
---@return table[] picker items
function Contacts.RecentItems()
	local db = EnsureDB()
	local known = snapshot and snapshot.known or {}
	return Rec().RecentItems(db.mailRecents, known, MeRecord())
end

-- Called by MailFSM after a successful send. Keeps the recipient at the top of the recents, without repeats.
---@param name string
---@return string[] the stored recents
function Contacts.RememberRecent(name)
	local db = EnsureDB()
	if Rec().IsSelfRecipient(name, MeRecord()) then
		Agio.Log("warn", "mail", "contacts.recent_self", "Refused to remember the connected character as a recipient")
		return db.mailRecents
	end
	local before = #db.mailRecents
	db.mailRecents = Rec().PushRecent(db.mailRecents, name, Rec().RECENTS_MAX)
	Agio.Log("info", "mail", "contacts.recent", "Recipient remembered", { before = before, count = #db.mailRecents })
	return db.mailRecents
end

-- The panel sets a listener while the picker is open and clears it on close.
---@param fn fun(event: string)|nil
function Contacts.SetListener(fn)
	listener = type(fn) == "function" and fn or nil
end

local function OnSocialChanged(event)
	if not listener then
		return
	end
	Agio.SafeCall("mail", "contacts.social", function()
		Contacts.ReadSocial()
		listener(event)
	end)
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	for _, ev in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP" }) do
		Agio.Events.RegisterWoWEvent(ev, function()
			Agio.SafeCall("mail", "contacts.register", Contacts.RegisterSelf, ev)
		end)
	end
	for _, ev in ipairs({
		"FRIENDLIST_UPDATE", "BN_FRIEND_INFO_CHANGED", "BN_FRIEND_ACCOUNT_ONLINE",
		"BN_FRIEND_ACCOUNT_OFFLINE", "GUILD_ROSTER_UPDATE",
	}) do
		Agio.Events.RegisterWoWEvent(ev, function()
			OnSocialChanged(ev)
		end)
	end
end

if Agio.OnReady then
	Agio.OnReady(function()
		Agio.SafeCall("mail", "contacts.ready", function()
			Contacts.RegisterSelf("ready")
		end)
	end)
end

return Contacts
