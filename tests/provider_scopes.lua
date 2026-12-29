-- Offline tests for the price scopes of the Agio Sync pricebook reader: the realm scope '<Ruleset>-<Faction>' comes from the
-- game rules (C_GameRules), with the realm name only as a fallback when C_GameRules is missing; the region scope is
-- 'Forever-<PORTAL>' or, on Hardcore, 'Forever-HC-<PORTAL>'. The pricebook is only read by the characters of its own region and ruleset.
-- The client is stubbed (C_GameRules, Enum, GetRealmName, UnitFactionGroup, GetCVar) and restored after each run.
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local Bridge = Agio.MarketProvider

local FACTIONS = { "Alliance", "Horde" }

-- Each ruleset with the game rules Agio reads for it. Hardcore wins over the others.
local RULESETS = {
	{ name = "Normal", rules = {} },
	{ name = "PvP", rules = { pvp = true } },
	{ name = "Roleplay", rules = { rp = true } },
	{ name = "Roleplay PvP", rules = { rp = true, pvp = true } },
	{ name = "Hardcore", rules = { hardcore = true, rp = true, pvp = true } },
}

-- Fake enum ids for the three game rules.
local RULE_ID = { hardcore = 1, rp = 2, pvp = 3 }
local RULE_OF_ID = { [1] = "hardcore", [2] = "rp", [3] = "pvp" }

-- Builds the stubbed C_GameRules and Enum for a case:
--   rules table  -> those flags are active, the others are not
--   "unknown"    -> IsGameRuleActive returns a non-boolean (a secret value)
--   nil          -> no C_GameRules at all (the fallback path)
local function RulesStub(rules)
	if rules == nil then
		return nil, nil
	end
	local enum = { GameRule = { HardcoreRuleset = RULE_ID.hardcore, RPRuleset = RULE_ID.rp, PvPRuleset = RULE_ID.pvp } }
	local gameRules = {
		IsGameRuleActive = function(id)
			if rules == "unknown" then
				return "secret"
			end
			return rules[RULE_OF_ID[id]] == true
		end,
	}
	return gameRules, enum
end

-- Runs fn with the stubbed client, refreshes the active scopes, then restores the real globals.
-- opts: realm (GetRealmName), faction (UnitFactionGroup), portal (CVar), rules (see RulesStub).
local function WithClient(opts, fn)
	local saved = {
		C_GameRules = _G.C_GameRules,
		Enum = _G.Enum,
		GetRealmName = _G.GetRealmName,
		UnitFactionGroup = _G.UnitFactionGroup,
		GetCVar = _G.GetCVar,
	}
	local gameRules, enum = RulesStub(opts.rules)
	_G.C_GameRules = gameRules
	_G.Enum = enum
	_G.GetRealmName = function() return opts.realm end
	_G.UnitFactionGroup = function() return opts.faction, opts.faction end
	_G.GetCVar = function(name)
		if type(name) == "string" and name:lower() == "portal" then
			return opts.portal
		end
		return nil
	end
	local ok, err = pcall(function()
		Bridge.RefreshScopes()
		fn()
	end)
	_G.C_GameRules = saved.C_GameRules
	_G.Enum = saved.Enum
	_G.GetRealmName = saved.GetRealmName
	_G.UnitFactionGroup = saved.UnitFactionGroup
	_G.GetCVar = saved.GetCVar
	if not ok then
		error(err, 0)
	end
end

-- Captures the warn-level log entries written while fn runs (Agio.Log is restored afterwards).
local function CaptureWarns(fn)
	local realLog = Agio.Log
	local warns = {}
	Agio.Log = function(level, mod, evt, msg, data, ...)
		if level == "warn" then
			warns[#warns + 1] = { mod = mod, evt = evt, data = data }
		end
		return realLog(level, mod, evt, msg, data, ...)
	end
	local ok, err = pcall(fn)
	Agio.Log = realLog
	if not ok then
		error(err, 0)
	end
	return warns
end

Test("Price scopes: each ruleset and faction gives its realm scope, and Hardcore is the only Forever-HC region", function()
	Bridge.ResetForTests()
	for _, ruleset in ipairs(RULESETS) do
		for _, faction in ipairs(FACTIONS) do
			WithClient({ realm = "Realm 1", faction = faction, portal = "US", rules = ruleset.rules }, function()
				local scopes = Bridge.GetActiveScopes()
				AssertEq(scopes.realm, ruleset.name .. "-" .. faction, ruleset.name .. " " .. faction .. " realm scope")
				local region = ruleset.name == "Hardcore" and "Forever-HC-US" or "Forever-US"
				AssertEq(scopes.region, region, ruleset.name .. " " .. faction .. " region scope")
			end)
		end
	end
	Bridge.ResetForTests()
end)

Test("Price scopes: Hardcore wins over Roleplay and PvP, and its region is Forever-HC-<PORTAL>", function()
	Bridge.ResetForTests()
	WithClient({ realm = "Realm 1", faction = "Horde", portal = "US", rules = { hardcore = true, rp = true, pvp = true } }, function()
		AssertEq(Bridge.GetActiveScopes().realm, "Hardcore-Horde", "Hardcore realm scope")
		AssertEq(Bridge.GetActiveScopes().region, "Forever-HC-US", "Hardcore region scope")
	end)
	Bridge.ResetForTests()
end)

Test("Price scopes: 'Roleplay PvP' is never confused with 'Roleplay' or 'PvP'", function()
	Bridge.ResetForTests()
	WithClient({ realm = "Realm 1", faction = "Alliance", portal = "US", rules = { rp = true, pvp = true } }, function()
		AssertEq(Bridge.GetActiveScopes().realm, "Roleplay PvP-Alliance", "both flags give Roleplay PvP")
	end)
	WithClient({ realm = "Realm 1", faction = "Alliance", portal = "US", rules = { rp = true } }, function()
		AssertEq(Bridge.GetActiveScopes().realm, "Roleplay-Alliance", "only Roleplay gives Roleplay")
	end)
	WithClient({ realm = "Realm 1", faction = "Alliance", portal = "US", rules = { pvp = true } }, function()
		AssertEq(Bridge.GetActiveScopes().realm, "PvP-Alliance", "only PvP gives PvP")
	end)
	Bridge.ResetForTests()
end)

Test("Price scopes: the region follows the client portal (US vs EU)", function()
	Bridge.ResetForTests()
	WithClient({ realm = "Realm 1", faction = "Horde", portal = "US", rules = {} }, function()
		AssertEq(Bridge.GetActiveScopes().region, "Forever-US", "US portal is the US region")
	end)
	WithClient({ realm = "Realm 1", faction = "Horde", portal = "EU", rules = {} }, function()
		AssertEq(Bridge.GetActiveScopes().region, "Forever-EU", "EU portal is the EU region")
	end)
	WithClient({ realm = "Realm 1", faction = "Horde", portal = "EU", rules = { hardcore = true, rp = true, pvp = true } }, function()
		AssertEq(Bridge.GetActiveScopes().region, "Forever-HC-EU", "Hardcore on EU")
	end)
	Bridge.ResetForTests()
end)

Test("Price scopes: unknown game rules leave the scopes nil and log one warn per session", function()
	Bridge.ResetForTests()
	local warns = CaptureWarns(function()
		WithClient({ realm = "Realm 1", faction = "Horde", portal = "US", rules = "unknown" }, function()
			AssertEq(Bridge.GetActiveScopes(), nil, "no scope while the ruleset is unknown")
		end)
		WithClient({ realm = "Realm 1", faction = "Horde", portal = "US", rules = "unknown" }, function()
			AssertEq(Bridge.GetActiveScopes(), nil, "still nil on the next refresh")
		end)
	end)
	AssertEq(#warns, 1, "the unresolved scope is reported once")
	AssertEq(warns[1].evt, "scope.unresolved", "warn event name")
	AssertEq(warns[1].data.realmReason, "rules_unknown", "the reason is logged")
	Bridge.ResetForTests()
end)

Test("Price scopes: without C_GameRules the ruleset falls back to the realm name", function()
	Bridge.ResetForTests()
	local warns = CaptureWarns(function()
		WithClient({ realm = "Realm 3 Roleplay", faction = "Alliance", portal = "US", rules = nil }, function()
			AssertEq(Bridge.GetActiveScopes().realm, "Roleplay-Alliance", "Roleplay from the realm name")
		end)
		WithClient({ realm = "Realm 4 Roleplay PvP", faction = "Alliance", portal = "US", rules = nil }, function()
			AssertEq(Bridge.GetActiveScopes().realm, "Roleplay PvP-Alliance", "Roleplay PvP from the realm name")
		end)
		WithClient({ realm = "realm", faction = "Alliance", portal = "US", rules = nil }, function()
			AssertEq(Bridge.GetActiveScopes(), nil, "a placeholder realm without rules has no scope")
		end)
	end)
	AssertEq(#warns, 1, "the placeholder realm is reported once")
	Bridge.ResetForTests()
end)

Test("Price scopes: the price series id is built from the resolved realm and region scopes", function()
	Bridge.ResetForTests()
	for _, ruleset in ipairs(RULESETS) do
		for _, faction in ipairs(FACTIONS) do
			WithClient({ realm = "Realm 1", faction = faction, portal = "US", rules = ruleset.rules }, function()
				local scopes = Bridge.GetActiveScopes()
				local slug = ruleset.name:lower():gsub(" ", "_")
				AssertEq(Bridge.SeriesIdOf(scopes.realm, scopes.region), "us." .. slug .. "." .. faction:lower(),
					"series for " .. ruleset.name .. " " .. faction)
			end)
		end
	end
	AssertEq(Bridge.SeriesIdOf("Normal-Horde", "Forever"), nil, "a bare Forever region is not a series")
	AssertEq(Bridge.SeriesIdOf("Horde", "Forever-US"), nil, "a realm scope needs a ruleset")
	Bridge.ResetForTests()
end)

Test("Price scopes: a character reads the pricebook of its own ruleset, never the one of another", function()
	Bridge.ResetForTests()
	TestPricebook.Set(TestAddonNs, { [9001] = { lowest = 100, typical = 120 } })
	WithClient({ realm = "Realm 1", faction = "Alliance", portal = "US", rules = { hardcore = true, rp = true, pvp = true } }, function()
		AssertEq(Bridge.GetItemPrices("i:9001"), nil, "a Hardcore character does not get the prices of Normal")
	end)
	WithClient({ realm = "Realm 1", faction = "Horde", portal = "US", rules = {} }, function()
		AssertEq(Bridge.GetItemPrices("i:9001").typical, 120, "a Normal character reads the pricebook of Normal")
	end)
	TestPricebook.Clear(TestAddonNs)
	Bridge.ResetForTests()
end)
end
