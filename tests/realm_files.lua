-- Offline tests for multi-realm price files (Agio_Realms): same-realm fast path, slot selection and freeing other
-- slots, missing/placeholder/disabled addon, late identity resolution, own/other/neutral prices from a slot, and refusal
-- of active pricebook and history from another realm. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Bridge = Agio.MarketProvider
	local Pricebook = Agio.Pricebook
	local PE = Agio.PriceEngine
	local ns = _G.TestAddonNs

	local ITEM = 990040
	local KEY = "i:990040"
	local COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }

	local function ActiveBook(region, ruleset, faction, lowest, typical)
		local data = {}
		data[ITEM] = { lowest or 1000, typical or 1100, 1050, 2, 3, 20000, 1080, 472000 }
		return {
			schema = "agio_vault.pricebook",
			schema_version = 2,
			as_of_date = "2026-12-10",
			no_value = 0,
			series = { region = region, ruleset = ruleset, faction = faction, external_key = "blizzard:1:1" },
			items = { columns = COLUMNS, data = data },
		}
	end

	local function RealmBook(region, ruleset, hordeRow, allianceRow, neutralRow, asOfDate)
		local dateStr = asOfDate or "2026-12-11"
		return {
			schema = "agio_vault.pricebook_houses",
			schema_version = 1,
			region = region,
			ruleset = ruleset,
			no_value = 0,
			houses = {
				horde = {
					as_of_date = dateStr, external_key = "test", label = "Horde",
					columns = COLUMNS, data = { [ITEM] = hordeRow },
				},
				alliance = {
					as_of_date = dateStr, external_key = "test", label = "Alliance",
					columns = COLUMNS, data = { [ITEM] = allianceRow },
				},
				neutral = {
					as_of_date = dateStr, external_key = "test", label = "Neutral",
					columns = COLUMNS, data = { [ITEM] = neutralRow },
				},
			},
		}
	end

	local function WithIdentity(opts, fn)
		local chars = Agio.Characters
		local savedGetCurrent = chars.GetCurrent
		local savedRulesetOf = chars.RulesetOf
		local savedReadGameRuleset = chars.ReadGameRuleset
		local savedGetCVar = _G.GetCVar
		local savedSeries = Bridge.GetActiveSeriesId
		local savedRegionRuleset = Bridge.GetActiveRegionRuleset
		local savedLoad = Agio.AddonsAdapter.Load

		chars.GetCurrent = function()
			return { faction = opts.faction, realm = opts.realm }
		end
		chars.RulesetOf = function()
			return opts.rulesetName
		end
		chars.ReadGameRuleset = function()
			if opts.rulesetCode then
				return opts.rulesetCode, nil
			end
			return nil, opts.rulesetReason or "rules_unavailable"
		end
		_G.GetCVar = function(name)
			if name == "Portal" then
				return opts.portal
			end
			return nil
		end
		if opts.series ~= false then
			Bridge.GetActiveSeriesId = function() return opts.series end
		end
		if opts.scope ~= false then
			Bridge.GetActiveRegionRuleset = function() return opts.scope end
		end
		if opts.load then
			Agio.AddonsAdapter.Load = opts.load
		end

		local ok, err = pcall(fn)

		chars.GetCurrent = savedGetCurrent
		chars.RulesetOf = savedRulesetOf
		chars.ReadGameRuleset = savedReadGameRuleset
		_G.GetCVar = savedGetCVar
		Bridge.GetActiveSeriesId = savedSeries
		Bridge.GetActiveRegionRuleset = savedRegionRuleset
		Agio.AddonsAdapter.Load = savedLoad
		if not ok then
			error(err, 0)
		end
	end

	local function Reset()
		Pricebook.ResetForTests()
		Bridge.ResetForTests()
		_G.TestPricebook.Clear(ns)
		ns.PricebookHouses = nil
		ns.PricebookRealms = nil
		ns.PricebookHistory = nil
		ns.PricebookClientStatus = nil
	end

	Test("Realms: files of the same realm never load Agio_Realms", function()
		Reset()
		local loads = {}
		Pricebook.Set("active", ActiveBook("us", "normal", "horde", 1234, 1500))
		WithIdentity({
			faction = "Horde",
			realm = "Realm 1 Normal",
			rulesetCode = "normal",
			portal = "US",
			series = "us.normal.horde",
			scope = "us.normal",
			load = function(name)
				loads[#loads + 1] = name
				return false
			end,
		}, function()
			Bridge.RefreshScopes()
			AssertEq(Bridge.HasActivePricebook(), true, "same-realm active pricebook is active")
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 1234, "same-realm price is read from active pricebook")
			AssertEq(#loads, 0, "Agio_Realms must not load when active file matches the realm")
		end)
		Reset()
	end)

	Test("Realms: active pricebook of another realm is never shown as the character's own", function()
		Reset()
		Pricebook.Set("active", ActiveBook("us", "normal", "horde", 9999, 10000))
		WithIdentity({
			faction = "Alliance",
			realm = "Realm 2 PvP",
			rulesetCode = "pvp",
			portal = "EU",
			series = "eu.pvp.alliance",
			scope = "eu.pvp",
			load = function() return false end,
		}, function()
			Bridge.RefreshScopes()
			AssertEq(Bridge.HasActivePricebook(), false, "other realm active pricebook is refused")
			AssertEq(Bridge.GetItemPrices(KEY), nil, "other realm prices are never returned")
			AssertEq(Bridge.GetStats().rows, 0, "stats report 0 rows when active pricebook is for another realm")
			AssertEq(PE.GetAvailability().provider, false, "availability reports no provider")
		end)
		Reset()
	end)

	Test("Realms: another realm in slot 2 loads once, frees slots 1 and 3, and serves own/other/neutral houses", function()
		Reset()
		local loads = {}
		local slotTable = {
			[1] = RealmBook("kr", "hardcore", { 1, 2, 0, 0, 0, 0, 0, 0 }, { 1, 2, 0, 0, 0, 0, 0, 0 }, { 1, 2, 0, 0, 0, 0, 0, 0 }),
			[2] = RealmBook(
				"eu", "pvp",
				{ 2100, 2200, 2300, 4, 5, 20001, 2150, 472100 }, -- horde (other faction for Alliance)
				{ 3100, 3200, 3300, 6, 7, 20001, 3150, 472200 }, -- alliance (own faction)
				{ 4100, 4200, 4300, 1, 2, 20001, 4150, 472300 }, -- neutral
				"2026-12-11"
			),
			[3] = RealmBook("tw", "normal", { 3, 4, 0, 0, 0, 0, 0, 0 }, { 3, 4, 0, 0, 0, 0, 0, 0 }, { 3, 4, 0, 0, 0, 0, 0, 0 }),
		}
		Pricebook.Set("active", ActiveBook("us", "normal", "horde", 9999, 10000))
		Pricebook.Set("status", { last_sync_unix = _G.time() - 600, state = "idle" })
		WithIdentity({
			faction = "Alliance",
			realm = "Realm 2 PvP",
			rulesetCode = "pvp",
			portal = "EU",
			series = "eu.pvp.alliance",
			scope = "eu.pvp",
			load = function(name)
				loads[#loads + 1] = name
				if name == "Agio_Realms" then
					Pricebook.Set("realms", slotTable)
					return true
				end
				return false
			end,
		}, function()
			-- Force initial load via RefreshScopes (before realms is published)
			Bridge.RefreshScopes()
			AssertEq(#loads, 1, "Agio_Realms loaded once")
			AssertEq(loads[1], "Agio_Realms", "loaded addon is Agio_Realms")
			AssertEq(slotTable[1], nil, "slot 1 was freed")
			AssertEq(slotTable[3], nil, "slot 3 was freed")
			AssertTrue(slotTable[2] ~= nil, "matching slot 2 is kept")

			AssertEq(Bridge.HasActivePricebook(), true, "slot 2 makes HasActivePricebook true")
			local own = Bridge.GetItemPrices(KEY)
			AssertTrue(own ~= nil, "own faction price comes from slot 2")
			AssertEq(own.lowest, 3100, "own faction lowest from slot 2")
			AssertEq(own.typical, 3200, "own faction typical from slot 2")
			AssertEq(own.asOfHour, 472200, "own faction asOfHour from slot 2")

			local ownHouse = Bridge.GetHouseItemPrices("alliance", KEY)
			AssertEq(ownHouse and ownHouse.lowest, 3100, "GetHouseItemPrices own house from slot 2")
			local otherHouse = Bridge.GetHouseItemPrices("horde", KEY)
			AssertEq(otherHouse and otherHouse.lowest, 2100, "GetHouseItemPrices other faction from slot 2")
			local neutralHouse = Bridge.GetHouseItemPrices("neutral", KEY)
			AssertEq(neutralHouse and neutralHouse.lowest, 4100, "GetHouseItemPrices neutral from slot 2")

			AssertEq(Bridge.GetHouseAsOfHour("alliance"), 472200, "own house asOfHour")
			AssertEq(Bridge.GetHouseAsOfHour("horde"), 472100, "other house asOfHour")
			AssertEq(Bridge.GetHouseAsOfHour("neutral"), 472300, "neutral house asOfHour")
			AssertEq(#Bridge.GetHouseItemIds("alliance"), 1, "own house item ids")
			AssertEq(#Bridge.GetAllItemKeys(), 1, "all item keys from slot 2")
			AssertEq(Bridge.GetStats().rows, 1, "stats rows from slot 2")
			AssertEq(Bridge.GetStats().source, "provider", "stats source is provider")

			local av = PE.GetAvailability()
			AssertEq(av.provider, true, "availability provider is true")
			local hav = PE.GetHousesAvailability()
			AssertEq(hav.houses.alliance, true, "houses availability alliance")
			AssertEq(hav.houses.horde, true, "houses availability horde")
			AssertEq(hav.houses.neutral, true, "houses availability neutral")

			-- Second refresh does not reload Agio_Realms
			Bridge.RefreshScopes()
			AssertEq(#loads, 1, "Agio_Realms is not loaded a second time")
		end)
		Reset()
	end)

	Test("Realms: no matching slot behaves as no Sync data", function()
		Reset()
		local loads = {}
		local slotTable = {
			[1] = RealmBook("kr", "hardcore", { 1, 2, 0, 0, 0, 0, 0, 0 }, { 1, 2, 0, 0, 0, 0, 0, 0 }, { 1, 2, 0, 0, 0, 0, 0, 0 }),
		}
		Pricebook.Set("active", ActiveBook("us", "normal", "horde", 9999, 10000))
		WithIdentity({
			faction = "Alliance",
			realm = "Realm 2 PvP",
			rulesetCode = "pvp",
			portal = "EU",
			series = "eu.pvp.alliance",
			scope = "eu.pvp",
			load = function(name)
				loads[#loads + 1] = name
				Pricebook.Set("realms", slotTable)
				return true
			end,
		}, function()
			Bridge.RefreshScopes()
			AssertEq(#loads, 1, "Agio_Realms attempted once")
			AssertEq(slotTable[1], nil, "non-matching slot 1 freed")
			AssertEq(Bridge.HasActivePricebook(), false, "no matching slot means no active pricebook")
			AssertEq(Bridge.GetItemPrices(KEY), nil, "no item prices")
			AssertEq(Bridge.GetHouseItemPrices("neutral", KEY), nil, "no neutral prices")
			AssertEq(PE.GetAvailability().provider, false, "availability provider is false")
		end)
		Reset()
	end)

	Test("Realms: placeholders only publish nothing and behave as no Sync data", function()
		Reset()
		local fakeNs = {}
		local chunk = assert(loadfile("Agio_Realms/pricebook_realm_1.lua"))
		chunk("Agio_Realms", fakeNs)
		local pub = assert(loadfile("Agio_Realms/Publish.lua"))
		pub("Agio_Realms", fakeNs)
		AssertEq(Pricebook.Get("realms"), nil, "placeholders publish nothing to the registry")
		Reset()
	end)

	Test("Realms: missing or disabled addon fails once and stays off", function()
		Reset()
		local attempts = 0
		Pricebook.Set("active", ActiveBook("us", "normal", "horde", 9999, 10000))
		WithIdentity({
			faction = "Alliance",
			realm = "Realm 2 PvP",
			rulesetCode = "pvp",
			portal = "EU",
			series = "eu.pvp.alliance",
			scope = "eu.pvp",
			load = function()
				attempts = attempts + 1
				return false
			end,
		}, function()
			Bridge.RefreshScopes()
			Bridge.RefreshScopes()
			AssertEq(attempts, 1, "failed load is attempted only once per session")
			AssertEq(Bridge.HasActivePricebook(), false, "no active pricebook after failed load")
			AssertEq(Bridge.GetItemPrices(KEY), nil, "no prices after failed load")
		end)
		Reset()
	end)

	Test("Realms: identity known late at login decides again and loads the matching slot", function()
		Reset()
		local loads = {}
		local identityKnown = false
		local slotTable = {
			[2] = RealmBook(
				"eu", "pvp",
				{ 2100, 2200, 0, 1, 1, 20001, 0, 472100 },
				{ 3100, 3200, 0, 1, 1, 20001, 0, 472200 },
				{ 4100, 4200, 0, 1, 1, 20001, 0, 472300 }
			),
		}
		Pricebook.Set("active", ActiveBook("us", "normal", "horde", 9999, 10000))
		local chars = Agio.Characters
		local savedGetCurrent = chars.GetCurrent
		local savedReadGameRuleset = chars.ReadGameRuleset
		local savedGetCVar = _G.GetCVar
		local savedLoad = Agio.AddonsAdapter.Load
		local savedSeries = Bridge.GetActiveSeriesId
		local savedScope = Bridge.GetActiveRegionRuleset

		chars.GetCurrent = function()
			if not identityKnown then
				return {}
			end
			return { faction = "Alliance", realm = "Realm 2 PvP" }
		end
		chars.ReadGameRuleset = function()
			if not identityKnown then
				return nil, "rules_unavailable"
			end
			return "pvp", nil
		end
		_G.GetCVar = function(name)
			if name == "Portal" then
				return identityKnown and "EU" or nil
			end
			return nil
		end
		Bridge.GetActiveSeriesId = function()
			return identityKnown and "eu.pvp.alliance" or nil
		end
		Bridge.GetActiveRegionRuleset = function()
			return identityKnown and "eu.pvp" or nil
		end
		Agio.AddonsAdapter.Load = function(name)
			loads[#loads + 1] = name
			if name == "Agio_Realms" then
				Pricebook.Set("realms", slotTable)
				return true
			end
			return false
		end

		local ok, err = pcall(function()
			Bridge.RefreshScopes()
			AssertEq(#loads, 0, "before identity is known, Agio_Realms is not loaded")
			AssertEq(Bridge.GetItemPrices(KEY), nil, "before identity is known, no prices are returned")

			identityKnown = true
			Bridge.RefreshScopes()
			AssertEq(#loads, 1, "once identity is known, Agio_Realms loads")
			AssertEq(Bridge.GetItemPrices(KEY).lowest, 3100, "prices from slot 2 are now returned")
		end)

		chars.GetCurrent = savedGetCurrent
		chars.ReadGameRuleset = savedReadGameRuleset
		_G.GetCVar = savedGetCVar
		Agio.AddonsAdapter.Load = savedLoad
		Bridge.GetActiveSeriesId = savedSeries
		Bridge.GetActiveRegionRuleset = savedScope
		if not ok then
			error(err, 0)
		end
		Reset()
	end)

	Test("Realms: pricebook_history of another realm is not used", function()
		Reset()
		Pricebook.Set("history", {
			series = { region = "us", ruleset = "normal", faction = "horde" },
			items = { [ITEM] = "472000,1000,1100,2|20000,1000,1100,2" },
		})
		WithIdentity({
			faction = "Alliance",
			realm = "Realm 2 PvP",
			rulesetCode = "pvp",
			portal = "EU",
			series = "eu.pvp.alliance",
			scope = "eu.pvp",
		}, function()
			Bridge.RefreshScopes()
			AssertEq(Bridge.HasHistory(), false, "history of another realm reports false")
			AssertEq(Bridge.GetHistoryPoints(KEY), nil, "history points of another realm are nil")
		end)
		Reset()
	end)

	Test("Realms: scope check is cached across 1000 reads of the same pricebook", function()
		Reset()
		local scopeCalls = 0
		Pricebook.Set("active", ActiveBook("us", "normal", "horde", 1234, 1500))
		local savedScope = Bridge.GetActiveRegionRuleset
		local savedSeries = Bridge.GetActiveSeriesId
		Bridge.GetActiveRegionRuleset = function()
			scopeCalls = scopeCalls + 1
			return "us.normal"
		end
		Bridge.GetActiveSeriesId = function() return "us.normal.horde" end
		local ok, err = pcall(function()
			for _ = 1, 1000 do
				local row = Bridge.GetItemPrices(KEY)
				AssertEq(row and row.lowest, 1234, "cached read still returns the price")
			end
			AssertEq(scopeCalls, 1, "scope function is called once across 1000 reads")
		end)
		Bridge.GetActiveRegionRuleset = savedScope
		Bridge.GetActiveSeriesId = savedSeries
		if not ok then
			error(err, 0)
		end
		Reset()
	end)

	Test("Realms: PriceEngine.GetPrice returns nil before identity is known and reads again after", function()
		Reset()
		local identityKnown = false
		local book = ActiveBook("us", "normal", "horde", 2222, 3333)
		Pricebook.Set("active", book)
		local chars = Agio.Characters
		local savedGetCurrent = chars.GetCurrent
		local savedReadGameRuleset = chars.ReadGameRuleset
		local savedGetCVar = _G.GetCVar
		local savedSeries = Bridge.GetActiveSeriesId
		local savedScope = Bridge.GetActiveRegionRuleset

		chars.GetCurrent = function()
			if not identityKnown then
				return {}
			end
			return { faction = "Horde", realm = "Realm 1 Normal" }
		end
		chars.ReadGameRuleset = function()
			if not identityKnown then
				return nil, "rules_unavailable"
			end
			return "normal", nil
		end
		_G.GetCVar = function(name)
			if name == "Portal" then
				return identityKnown and "US" or nil
			end
			return nil
		end
		Bridge.GetActiveSeriesId = function()
			return identityKnown and "us.normal.horde" or nil
		end
		Bridge.GetActiveRegionRuleset = function()
			return identityKnown and "us.normal" or nil
		end

		local ok, err = pcall(function()
			Bridge.RefreshScopes()
			local before = PE.GetPrice(KEY)
			AssertEq(before.lowest, nil, "lowest is nil before identity is known")
			AssertEq(before.typical, nil, "typical is nil before identity is known")

			identityKnown = true
			Bridge.RefreshScopes()
			local after = PE.GetPrice(KEY)
			AssertEq(after.lowest, 2222, "lowest is read again after identity is known")
			AssertEq(after.typical, 3333, "typical is read again after identity is known")
		end)

		chars.GetCurrent = savedGetCurrent
		chars.ReadGameRuleset = savedReadGameRuleset
		_G.GetCVar = savedGetCVar
		Bridge.GetActiveSeriesId = savedSeries
		Bridge.GetActiveRegionRuleset = savedScope
		if not ok then
			error(err, 0)
		end
		Reset()
	end)
end
