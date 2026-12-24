-- Offline tests of the module-owned configuration: a module declares its own preference keys (spec.schema, the field format of
-- Core/ConfigSchema.lua) in its Agio.Modules.Register spec, and Core/Config.lua adds them to the schema, the defaults and the
-- store only while the module is registered. Covered: an absent module leaves no key, default, page, builder or snapshot
-- entry behind and its saved values are kept untouched; a registered module gets its defaults and its builders; a refused
-- schema leaves no trace.
-- Loaded by tests/run.lua, after the farm, arbitrage and professions files (their registrations are the "loaded" state):
--   assert(loadfile("../tests/module_owned_config.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	-- The modules are loaded by earlier tests. A filtered run (AGIO_TEST_FILTER) skips those, so a missing module fails
	-- one test here instead of aborting the whole run.
	if not (Agio.Modules and Agio.Config and Agio.ConfigSchema and Agio.UI and Agio.UI.ConfigWindow and Agio.UI.ConfigPages) then
		Test("Module-owned config: the core and the optional modules are loaded first", function()
			AssertTrue(false, "module_owned_config: the core and the optional modules must be loaded first")
		end)
		return
	end

	local Kind = Agio.Enums.ConfigKind
	local Page = Agio.Enums.ConfigPage
	local Field = Agio.ConfigSchema.Field

	-- The keys the Farm, Arbitrage and Professions modules own (their schema in the module registrations).
	local MODULE_KEYS = {
		"farmValueMode", "farmGreyAtVendor", "farmWindowAlpha", "farmAutoStart", "farmLootAlertEnabled", "farmLootAlertThreshold",
		"farmLootAlertSound", "dealsColumns", "dealsColumnOrder", "dealsDirections", "dealsOpenDirection", "dealsOnlyWithSales",
		"dealsOpenKind", "dealsHiddenItems", "profHubAHFeePct", "profHubMinDataAgeDays", "profHubPriceMode", "profColumns", "profColumnOrder",
	}
	local MODULE_PAGES = { "farm", "deals", "prof" }

	-- Runs fn with every registration and module schema taken away (a core-only client), then gives them back, also when fn
	-- fails: the failure is logged and raised again. The store (_G.AgioDB, Agio.db) is restored as well.
	local function CoreOnly(fn)
		local snap = Agio.Modules.SnapshotForTests()
		local savedDb, savedAgioDb = _G.AgioDB, Agio.db
		local ok, err = pcall(fn)
		Agio.Modules.RestoreForTests(snap)
		_G.AgioDB, Agio.db = savedDb, savedAgioDb
		if not ok then
			Agio.Log("error", "test", "module_owned.failed", "module_owned_config: a test failed", { error = tostring(err) })
			error(err, 0)
		end
	end

	-- Loads the store from `db` (a fresh one when nil) with Config.Init, the way a client does at login.
	local function InitOn(db)
		_G.AgioDB = db or {}
		Agio.db = nil
		Agio.Config.Init()
		return Agio.db
	end

	Test("Module-owned config: without the modules Init writes none of their keys and they have no default", function()
		CoreOnly(function()
			local db = InitOn({})
			for _, key in ipairs(MODULE_KEYS) do
				AssertEq(db[key], nil, key .. " is not written without its module")
				AssertEq(Agio.Config.Get(key), nil, key .. " has no default without its module")
				AssertEq(Agio.ConfigSchema.BY_KEY[key], nil, key .. " is not in the schema without its module")
			end
			AssertEq(db.uiToastsEnabled, true, "a core default is still written")
		end)
	end)

	Test("Module-owned config: without the modules no page of theirs is listed and no key is in the window's snapshot", function()
		CoreOnly(function()
			local listed = {}
			for _, spec in Agio.Modules.Each() do
				for _, page in ipairs(spec.pages) do
					listed[page.key] = true
				end
			end
			for _, pageKey in ipairs(MODULE_PAGES) do
				AssertEq(listed[pageKey], nil, "the page " .. pageKey .. " is not in the navigation without its module")
			end
			local inSnapshot = {}
			for _, key in ipairs(Agio.UI.ConfigWindow.SnapshotKeys()) do
				inSnapshot[key] = true
			end
			for _, key in ipairs(MODULE_KEYS) do
				AssertEq(inSnapshot[key], nil, key .. " is not compared or restored without its module")
			end
			AssertEq(inSnapshot.uiToastsEnabled, true, "a core key stays in the snapshot")
		end)
	end)

	Test("Module-owned config: without the modules their saved values are kept untouched", function()
		local saved = { farmValueMode = "vendor", profHubAHFeePct = 5, dealsColumns = { name = false } }
		CoreOnly(function()
			local db = InitOn(saved)
			AssertEq(db.farmValueMode, "vendor", "the saved farm value is kept while the farm module is absent")
			AssertEq(db.profHubAHFeePct, 5, "the saved cut is kept while the professions module is absent")
			AssertEq(db.dealsColumns.name, false, "the saved column map is kept")
		end)
		-- The modules are back: the same saved profile keeps its saved values.
		local db = InitOn(saved)
		AssertEq(db.farmValueMode, "vendor", "the saved farm value stays once its module is registered")
		AssertEq(db.profHubAHFeePct, 5, "the saved cut stays once its module is registered")
	end)

	Test("Module-owned config: a synthetic module registered on a loaded store gets its defaults at once", function()
		CoreOnly(function()
			local db = InitOn({ testLoadedKey = true })
			local ok = Agio.Modules.Register({
				key = "testLoaded",
				addon = "Agio_TestLoaded",
				schema = {
					Field("testLoadedKey", Kind.BOOLEAN, Page.STATE, false),
					Field("testLoadedNew", Kind.BOOLEAN, Page.STATE, true),
				},
			})
			AssertEq(ok, true, "the synthetic module registers")
			AssertEq(db.testLoadedKey, true, "the saved value of the loaded store stays")
			AssertEq(Agio.Config.Get("testLoadedNew"), true, "the new key gets its default on the loaded store")
			AssertEq(db.testLoadedNew, true, "the default is written to the loaded store at once")
		end)
	end)

	Test("Module-owned config: with the modules registered their defaults appear and their pages carry the module builders", function()
		AssertEq(Agio.Modules.Has("farm"), true, "the farm module is registered by the test run")
		AssertEq(Agio.Modules.Has("deals"), true, "the arbitrage module is registered by the test run")
		AssertEq(Agio.Modules.Has("prof"), true, "the professions module is registered by the test run")
		local db = InitOn({})
		AssertEq(db.farmValueMode, Agio.Enums.FarmValueMode.BEST, "the farm value mode defaults to best")
		AssertEq(db.farmWindowAlpha, 1.0, "the farm widget opacity defaults to 100%")
		AssertEq(db.fastLootEnabled, false, "fast loot is off by default")
		AssertEq(db.dealsOpenKind, "others", "the arbitrage window opens on the others tab")
		AssertEq(db.profHubAHFeePct, 0, "the professions cut defaults to Auto")
		AssertEq(db.profHubMinDataAgeDays, 7, "the professions data age defaults to 7 days")
		AssertEq(db.profHubPriceMode, "min", "the advisor price mode defaults to Minimum")
		AssertEq(type(db.dealsColumns), "table", "the arbitrage columns are written with their default")
		AssertEq(type(db.profColumnOrder), "table", "the professions column order is written with its default")

		local builders = {}
		for _, spec in Agio.Modules.Each() do
			for _, page in ipairs(spec.pages) do
				if page.build then
					builders[page.key] = page.build
				end
			end
		end
		AssertEq(type(builders.farm), "function", "the farm page carries its module builder")
		AssertEq(type(builders.deals), "function", "the arbitrage page carries its module builder")
		AssertEq(type(builders.prof), "function", "the professions page carries its module builder")

		-- A module's builder gets the window's ctx and hands it to its own page (the spy stands in for the page).
		local ctx = {}
		local received
		local realCreate = Agio.UI.ConfigPages.Farm.Create
		Agio.UI.ConfigPages.Farm.Create = function(given)
			received = given
			return { pages = {} }
		end
		builders.farm(ctx)
		Agio.UI.ConfigPages.Farm.Create = realCreate
		AssertEq(received, ctx, "the module builder is called with the window's ctx")
	end)

	Test("Module-owned config: a schema that repeats a core key or another module's key, or has a bad kind, is refused without a trace", function()
		CoreOnly(function()
			InitOn({})
			local fieldsBefore = #Agio.ConfigSchema.FIELDS
			local clash = Agio.Modules.Register({
				key = "clash",
				addon = "Agio_Clash",
				schema = { Field("uiToastsEnabled", Kind.BOOLEAN, Page.UI, false) },
			})
			AssertEq(clash, false, "a key of the core is refused")
			AssertEq(Agio.Modules.Has("clash"), false, "the refused module is not registered")
			AssertEq(Agio.ConfigSchema.BY_KEY.uiToastsEnabled.default, true, "the core field keeps its default")

			local first = Agio.Modules.Register({
				key = "testA",
				addon = "Agio_TestA",
				schema = { Field("testAKey", Kind.BOOLEAN, Page.UI, true) },
			})
			AssertEq(first, true, "the first synthetic module registers")
			local second = Agio.Modules.Register({
				key = "testB",
				addon = "Agio_TestB",
				schema = { Field("testAKey", Kind.BOOLEAN, Page.UI, false) },
			})
			AssertEq(second, false, "a key of another module is refused")
			AssertEq(Agio.Modules.Has("testB"), false, "the second module is not registered")
			AssertEq(Agio.ConfigSchema.BY_KEY.testAKey.default, true, "the first module's field keeps its default")

			local badKind = Agio.Modules.Register({
				key = "testC",
				addon = "Agio_TestC",
				schema = { Field("testCKey", "NOT_A_KIND", Page.UI, true) },
			})
			AssertEq(badKind, false, "a field with an unknown kind is refused")
			AssertEq(Agio.ConfigSchema.BY_KEY.testCKey, nil, "the refused field is not in the schema")
			AssertEq(#Agio.ConfigSchema.FIELDS, fieldsBefore + 1, "only the accepted module's field joined the schema")
		end)
	end)
end
