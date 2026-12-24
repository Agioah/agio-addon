-- Offline tests of the core identity fixes of QA round 2 (2026-11-26): a live read that gives a GUID and no realm is
-- resolved among several same-name records; the realm is read from the other client calls; a read given up while the
-- logged-in character is unknown starts again when the character becomes known. Client calls are stand-ins, restored
-- afterwards, and the profession windows' login prewarm runner (prof.prewarm start and end). Synthetic data only.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/core_qa2.lua"))()(Test, AssertEq, AssertTrue)

return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local C = Agio.Characters
local Cap = Agio.InventoryCapture
local Listeners = _G.__inventoryWoWListeners
local F = assert(loadfile("../tests/fixtures/inventory_fixtures.lua"))()

local GLOBALS = { "UnitName", "GetRealmName", "GetNormalizedRealmName", "UnitGUID", "UnitFullName",
	"GetPlayerInfoByGUID", "UnitClass", "UnitRace", "UnitFactionGroup", "UnitLevel", "UnitSex",
	"C_Timer", "C_Container", "C_Item", "ItemLocation", "InCombatLockdown" }

-- The live client read of the logged-in character. An override of false leaves the field absent from the client.
local function Live(overrides)
	local live = {
		name = "Ana", surname = "Ruiz", realm = nil, normalized = nil, fullRealm = nil, infoRealm = nil,
		guid = "Player-1-ANA", class = "WARRIOR", race = "Human", faction = "Alliance", level = 20,
		bags = F.BAGS,
	}
	for k, v in pairs(overrides or {}) do
		live[k] = v
	end
	return live
end

-- A live field: false is absent (nil) on the client.
local function F_(value)
	if value == false then
		return nil
	end
	return value
end

-- Installs the live read as the client globals. C_Timer, C_Container and C_Item are the stand-ins of the capture.
local function InstallLive(live, queue)
	_G.UnitName = function() return F_(live.name), F_(live.surname) end
	_G.GetRealmName = function() return F_(live.realm) end
	_G.GetNormalizedRealmName = function() return F_(live.normalized) end
	_G.UnitGUID = function() return F_(live.guid) end
	_G.UnitFullName = function() return F_(live.name), F_(live.fullRealm) end
	_G.GetPlayerInfoByGUID = function()
		return nil, nil, nil, nil, nil, F_(live.name), F_(live.infoRealm)
	end
	_G.UnitClass = function() return F_(live.class) and "Guerrero" or nil, F_(live.class) end
	_G.UnitRace = function() return F_(live.race) and "Humano" or nil, F_(live.race) end
	_G.UnitFactionGroup = function() return F_(live.faction) end
	_G.UnitLevel = function() return F_(live.level) end
	_G.UnitSex = function() return 2 end
	_G.InCombatLockdown = function() return false end
	_G.C_Timer = { After = function(_, fn) queue[#queue + 1] = fn end }
	_G.C_Container = {
		GetContainerNumSlots = function(bag)
			local c = live.bags[bag]
			return c and #c or 0
		end,
		GetContainerItemInfo = function(bag, slot)
			local c = live.bags[bag]
			return c and c[slot] or nil
		end,
	}
	_G.C_Item = nil
	_G.ItemLocation = { CreateFromBagAndSlot = function() return {} end }
end

-- Runs fn with a fresh registry holding `store`, the live client `live` and a clean session. Restores everything.
local function WithClient(store, live, fn)
	local saved = {}
	for _, name in ipairs(GLOBALS) do
		saved[name] = _G[name]
	end
	local savedDB, savedTWDB = _G.AgioDB, Agio.db
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	Agio.ClearLog()
	Agio.Config.Set("logLevel", "info")
	Agio.db.accountCharacters = store or {}
	Cap.ResetForTests()
	C.ResetSessionForTests()
	local queue = {}
	InstallLive(live, queue)

	local ok, err = pcall(fn, queue)

	for _, name in ipairs(GLOBALS) do
		_G[name] = saved[name]
	end
	_G.AgioDB, Agio.db = savedDB, savedTWDB
	C.ResetSessionForTests()
	Cap.ResetForTests()
	if not ok then
		error(err, 0)
	end
end

-- Log entries of the characters module with one event name.
local function CharLogs(event)
	local out = {}
	for _, e in ipairs(Agio.GetLogs()) do
		if e.module == "characters" and e.event == event then
			out[#out + 1] = e
		end
	end
	return out
end

local function RecordCount()
	local n = 0
	for _ in pairs(Agio.db.accountCharacters) do
		n = n + 1
	end
	return n
end

-- Three same-name records, none with a GUID: the logged-in one (class, level and a login) and two legacy records.
local function SameNameStore()
	return {
		["Ana Ruiz@normal"] = { name = "Ana Ruiz", baseName = "Ana", surname = "Ruiz", fullName = "Ana Ruiz",
			realm = "Realm 3 Normal", realmKey = "normal", class = "WARRIOR", race = "Human", faction = "Alliance",
			level = 20, seen = 300 },
		["Ana@pve"] = { name = "Ana", realm = "pve", realmKey = "pve", seen = 0 },
		["Ana Ruiz@pvp"] = { name = "Ana Ruiz", realm = "pvp", realmKey = "pvp", seen = 10 },
	}
end

Test("Core identity QA2: a GUID with no realm resolves among three same-name records, stores the GUID, and the next read matches by GUID", function()
	WithClient(SameNameStore(), Live({ realm = false }), function()
		local rec = C.RegisterCurrent()
		AssertTrue(rec ~= nil, "the live character is registered, not ambiguous")
		AssertEq(rec.guid, "Player-1-ANA", "the live GUID is stored on the matched record")
		AssertEq(rec.realmKey, "normal", "the matched record keeps its own realm")
		AssertEq(RecordCount(), 3, "no record is created or duplicated")
		AssertEq(Agio.db.accountCharacters["Ana Ruiz@normal"].guid, "Player-1-ANA", "the logged-in record got the GUID")
		AssertEq(Agio.db.accountCharacters["Ana Ruiz@pvp"].guid, nil, "the other records are left as they were")

		local resolved = CharLogs("register.resolved")
		AssertEq(#resolved, 1, "one register.resolved entry")
		AssertEq(resolved[1].level, "info", "logged at info")
		AssertEq(resolved[1].data and resolved[1].data.how, "recent", "it says how it was resolved")

		-- Next session: the GUID finds the record uniquely.
		C.ResetSessionForTests()
		AssertEq(C.GetCurrentKey(), "Ana Ruiz@normal", "the key is found without a realm")
		C.ResetSessionForTests()
		C.RegisterCurrent()
		local again = CharLogs("register.resolved")
		AssertEq(#again, 2, "the second resolution is logged too")
		AssertEq(again[2].data.how, "guid", "the second read matches by GUID")
	end)
end)

Test("Core identity QA2: the resolution logs carry no name, realm or GUID value", function()
	WithClient(SameNameStore(), Live({ realm = false }), function()
		C.RegisterCurrent()
		for _, e in ipairs(CharLogs("register.resolved")) do
			for k, v in pairs(e.data or {}) do
				AssertTrue(k == "how", "only the resolution kind is logged, found " .. tostring(k))
				AssertTrue(v ~= "Ana Ruiz" and v ~= "Player-1-ANA" and v ~= "normal", "no identity value in the log")
			end
		end
	end)
end)

Test("Core identity QA2: without a GUID, several same-name records under different realms stay ambiguous: no key, one warning", function()
	local store = {
		["Pat Lee@pve"] = { name = "Pat Lee", realm = "pve", realmKey = "pve", seen = 3 },
		["Pat Lee@pvp"] = { name = "Pat Lee", realm = "pvp", realmKey = "pvp", seen = 2 },
	}
	WithClient(store, Live({ name = "Pat", surname = "Lee", guid = false, class = false, race = false, level = false }), function()
		AssertEq(C.RegisterCurrent(), nil, "nothing is registered")
		AssertEq(C.RegisterCurrent(), nil, "and on the third")
		AssertEq(C.GetCurrentKey(), nil, "no key is guessed")
		AssertEq(#CharLogs("register.ambiguous"), 1, "the ambiguity is logged once per session, not on every call")
		AssertEq(RecordCount(), 2, "the registry is untouched")
	end)
end)

Test("Core identity QA2: a GUID does not decide between two records with different known GUIDs when the live read has none", function()
	local store = {
		["Pat Lee@pve"] = { name = "Pat Lee", realm = "pve", realmKey = "pve", guid = "Player-1-PVE", seen = 3,
			class = "MAGE", level = 20 },
		["Pat Lee@pvp"] = { name = "Pat Lee", realm = "pvp", realmKey = "pvp", guid = "Player-1-PVP", seen = 9,
			class = "MAGE", level = 20 },
	}
	WithClient(store, Live({ name = "Pat", surname = "Lee", realm = false, guid = false, class = false, race = false, level = false }), function()
		AssertEq(C.RegisterCurrent(), nil, "two records with known GUIDs are indistinguishable without a GUID")
		AssertEq(C.GetCurrentKey(), nil, "no key is guessed")
	end)
end)

Test("Core identity QA2: with a GUID, records of different known classes stay ambiguous", function()
	local store = {
		["Pat Lee@pve"] = { name = "Pat Lee", realm = "pve", realmKey = "pve", class = "WARRIOR", level = 20, seen = 300 },
		["Pat Lee@pvp"] = { name = "Pat Lee", realm = "pvp", realmKey = "pvp", class = "MAGE", level = 20, seen = 300 },
	}
	-- The live read gives the GUID but no class, so both records agree with it by name.
	WithClient(store, Live({ name = "Pat", surname = "Lee", realm = false, class = false, race = false, level = false }), function()
		AssertEq(C.RegisterCurrent(), nil, "different classes are indistinguishable")
		AssertEq(#CharLogs("register.ambiguous"), 1, "and the ambiguity is logged")
	end)
end)

Test("Core identity QA2: with a GUID, equal records (same recency, no login) stay ambiguous rather than guessing", function()
	local store = {
		["Ana Ruiz@pve"] = { name = "Ana Ruiz", realm = "pve", realmKey = "pve", seen = 0 },
		["Ana Ruiz@pvp"] = { name = "Ana Ruiz", realm = "pvp", realmKey = "pvp", seen = 0 },
	}
	WithClient(store, Live({ realm = false, class = false, race = false, level = false }), function()
		AssertEq(C.RegisterCurrent(), nil, "no record is logged in and none is more recent")
	end)
end)

Test("Core identity QA2: the realm is read from UnitFullName, then from GetPlayerInfoByGUID, never from a placeholder", function()
	WithClient({}, Live({ realm = false, fullRealm = "Realm" }), function()
		_G.UnitFullName = function() return "Ana", "Realm" end
		local a = C.RegisterCurrent()
		AssertEq(a and a.realmKey, "realm", "a placeholder realm from UnitFullName is not a real realm")
		AssertEq(C.GetCurrentKey(), "Ana Ruiz@realm", "the placeholder key stays until a real realm is read")
	end)
	WithClient({}, Live({ realm = false, fullRealm = "", infoRealm = "Realm 3 Normal" }), function()
		local rec = C.RegisterCurrent()
		AssertEq(rec and rec.realmKey, "normal", "GetPlayerInfoByGUID gives the real realm")
		AssertEq(C.GetCurrentKey(), "Ana Ruiz@normal", "the key follows the realm read from the GUID")
	end)
	WithClient({}, Live({ realm = false, fullRealm = "Realm 3 Normal" }), function()
		local rec = C.RegisterCurrent()
		AssertEq(rec and rec.realmKey, "normal", "UnitFullName gives the real realm")
	end)
	WithClient({}, Live({ realm = "Realm 3 Normal" }), function()
		_G.UnitFullName = function() error("injected UnitFullName failure") end
		local rec = C.RegisterCurrent()
		AssertEq(rec and rec.realmKey, "normal", "GetRealmName wins")
		local errors = 0
		for _, e in ipairs(Agio.GetLogs()) do
			if e.level == "error" then errors = errors + 1 end
		end
		AssertEq(errors, 0, "the fallbacks are not read when the first realm is usable")
	end)
	WithClient({}, Live({ realm = false, fullRealm = false, infoRealm = false }), function()
		_G.UnitFullName = function() error("injected UnitFullName failure") end
		local rec = C.RegisterCurrent()
		AssertEq(rec and rec.realmKey, "realm", "a failing fallback is logged and the read goes on with the placeholder")
		local errors = 0
		for _, e in ipairs(Agio.GetLogs()) do
			if e.level == "error" then errors = errors + 1 end
		end
		AssertTrue(errors >= 1, "the failing call is logged as an error, never swallowed")
	end)
end)

Test("Core identity QA2: a read given up while the character is unknown starts again when the character becomes known", function()
	local live = Live({ name = false, surname = false, realm = false, guid = false })
	WithClient({}, live, function(queue)
		local function Pump()
			local guard = 0
			while #queue > 0 do
				guard = guard + 1
				if guard > 200 then error("the timer queue does not drain") end
				table.remove(queue, 1)()
			end
		end
		for _, fn in ipairs(Listeners.BAG_UPDATE_DELAYED or {}) do fn() end
		Pump()
		local given = 0
		for _, e in ipairs(Agio.GetLogs()) do
			if e.module == "inventory" and e.event == "source_skipped" and e.data and e.data.reason == "character_unknown" then
				given = given + 1
			end
		end
		AssertEq(given, 1, "the bag read is given up while the character is unknown")
		AssertEq(Agio.db.inventory and Agio.db.inventory.chars and next(Agio.db.inventory.chars), nil, "nothing is stored yet")

		-- The client reports the character (no bag event follows): the registry resolves it and the read starts again.
		live.name, live.surname, live.guid = "Ana", "Ruiz", "Player-1-ANA"
		live.realm = "Realm 3 Normal"
		local rec = C.RegisterCurrent()
		AssertTrue(rec ~= nil, "the character is registered")
		Pump()
		local stored = Agio.db.inventory and Agio.db.inventory.chars and Agio.db.inventory.chars["Ana Ruiz@normal"]
		AssertTrue(stored ~= nil and stored.sources.bags ~= nil, "the given-up bag read captures once the character is known")
		AssertEq(stored.sources.bags.items[F.ITEM_A], 40, "the stored bags are the client's bags")
	end)
	Cap.ResetForTests()
end)

Test("Professions prewarm QA2: the runner logs prof.prewarm start and end with a duration, runs each step once, and waits for a deferred step", function()
	local AM = Agio.MODULES.AdvisorModel
	local savedTimer, savedCombat = _G.C_Timer, _G.InCombatLockdown
	local queue = {}
	_G.C_Timer = { After = function(_, cb) queue[#queue + 1] = cb end }
	_G.InCombatLockdown = function() return false end
	Agio.ClearLog()

	local ran, deferredDone = {}, nil
	local started = AM.RunPrewarm({
		{ name = "quick", run = function(done) ran[#ran + 1] = "quick"; done() end },
		{ name = "deferred", run = function(done) ran[#ran + 1] = "deferred"; deferredDone = done end },
	})
	local function Drain()
		local guard = 0
		while #queue > 0 do
			guard = guard + 1
			if guard > 100 then error("the queue does not drain") end
			table.remove(queue, 1)()
		end
	end
	Drain()
	AssertEq(started, true, "the runner starts")
	AssertEq(#ran, 2, "both steps started")
	local function ProfLogs(event)
		local out = {}
		for _, e in ipairs(Agio.GetLogs()) do
			if e.module == "prof.prewarm" and e.event == event then out[#out + 1] = e end
		end
		return out
	end
	AssertEq(#ProfLogs("start"), 1, "the start is logged")
	AssertEq(#ProfLogs("end"), 0, "the end waits for the deferred step")
	AssertTrue(deferredDone ~= nil, "the deferred step is waiting")

	deferredDone()
	Drain()
	local ends = ProfLogs("end")
	AssertEq(#ends, 1, "the end is logged once, when the last step is done")
	AssertEq(ends[1].data.steps, 2, "the end says how many steps ran")
	AssertTrue(type(ends[1].data.durationSec) == "number" and ends[1].data.durationSec >= 0, "the end carries a duration")

	_G.C_Timer, _G.InCombatLockdown = savedTimer, savedCombat
end)
end
