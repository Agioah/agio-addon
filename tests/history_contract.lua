-- Contract tests with the Agio Sync app (the desktop app reads what Agio writes, and the addon reads what the app
-- writes). The fixtures are copies of the app's own files:
--   tests/fixtures/pricebook_history_app.lua  the pricebook_history.lua the app writes (render_history_lua in
--                                             client/src/writer.rs, for a Roleplay PvP house: roleplay_pvp, horde)
--   tests/fixtures/history_wanted_app.lua     the historyWanted sample the app parses (desktop/src-tauri/tests/fixtures)
-- The ruleset codes are the app's (desktop/src-tauri/src/detect.rs, RULESETS). Loaded by tests/run.lua, which passes its
-- helpers in (TestAddonNs, TestPricebookHistory).
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local PE = Agio.PriceEngine
local H = Agio.History365
local Bridge = Agio.MarketProvider

local function Fresh()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	_G.AgioHistoryStore = nil
	Agio.historyDB = nil
	H.ResetLRU()
	Bridge.ResetForTests()
	TestPricebookHistory.Clear(TestAddonNs)
end

-- Runs fn with the active price series set to `series`, then restores it (also when fn fails).
local function WithActiveSeries(series, fn)
	local previous = Agio.TestSeriesId
	Agio.TestSeriesId = series
	local ok, err = pcall(fn)
	Agio.TestSeriesId = previous
	if not ok then
		error(err, 0)
	end
end

-- The app's rulesets: the name the realm carries, and the code the app writes.
local APP_RULESETS = {
	{ name = "Normal", code = "normal" },
	{ name = "PvP", code = "pvp" },
	{ name = "Roleplay", code = "roleplay" },
	{ name = "Roleplay PvP", code = "roleplay_pvp" },
	{ name = "Hardcore", code = "hardcore" },
}

Test("Ruleset codes: each Forever ruleset names its price series with the app's code", function()
	for _, r in ipairs(APP_RULESETS) do
		AssertEq(Bridge.SeriesIdOf(r.name .. "-Horde", "Forever-US"), "us." .. r.code .. ".horde",
			r.name .. " names the series with the code " .. r.code)
	end
	AssertEq(Bridge.SeriesIdOf("Roleplay PvP-Alliance", "Forever-HC-US"), "us.roleplay_pvp.alliance",
		"the Hardcore region keeps the Roleplay PvP code for a Roleplay PvP realm")
	AssertEq(Bridge.SeriesIdOf("Mystery-Horde", "Forever-US"), nil, "a ruleset the app does not have is no series")
end)

Test("History header contract: the app's roleplay_pvp pricebook history is read for its own house only", function()
	Fresh()
	local ns = {}
	local chunk = assert(loadfile("../tests/fixtures/pricebook_history_app.lua"))
	chunk("Agio", ns)
	AssertEq(ns.PricebookHistory.schema, "agio_vault.history", "the app's schema")
	AssertEq(ns.PricebookHistory.schema_version, 1, "the app's schema version")
	AssertEq(ns.PricebookHistory.series.ruleset, "roleplay_pvp", "the app's ruleset code")
	TestAddonNs.PricebookHistory = ns.PricebookHistory
	-- The clock stands on the fixture's as_of_date (2026-12-02, day 20789 at noon UTC): its daily points stay inside the 14-day
	-- window whatever the date the suite runs on.
	local realTime = _G.time
	_G.time = function(t)
		if t ~= nil then
			return realTime(t)
		end
		return 20789 * 86400 + 43200
	end
	local ok, err = pcall(function()
	local today = H.TodayKey()

	WithActiveSeries("us.roleplay_pvp.horde", function()
		AssertEq(PE.HasPricebookHistory("i:2589"), true, "the house's history is read")
		local pe = PE.GetPrice("i:2589", today)
		AssertEq(pe.lowest, 4500, "the app's minimum")
		AssertEq(pe.typical, 4600, "the app's market")
		AssertEq(pe.typicalSource, "pricebook_history", "tagged as the pricebook history")
		AssertEq(PE.HasPricebookHistory("i:6532"), true, "an item with only a daily point is read too")
	end)

	WithActiveSeries("us.roleplay-pvp.horde", function()
		AssertEq(PE.HasPricebookHistory("i:2589"), false, "the slug form does not match the app's header")
	end)

	WithActiveSeries("us.roleplay_pvp.alliance", function()
		AssertEq(PE.HasPricebookHistory("i:2589"), false, "another house's history is not read")
	end)
	end)
	_G.time = realTime
	TestAddonNs.PricebookHistory = nil
	if not ok then
		error(err, 0)
	end
end)

Test("historyWanted contract: the app's sample reads with integer ids, and the addon writes the same shape", function()
	Fresh()
	local env = {}
	local chunk = assert(loadfile("../tests/fixtures/history_wanted_app.lua"))
	setfenv(chunk, env)
	chunk()
	local sample = env.AgioDB.historyWanted
	AssertEq(sample.version, 1, "the app reads version 1")
	AssertEq(type(sample.writtenAt), "number", "writtenAt is a time")
	AssertEq(sample.items[2589], "requested", "an integer id with its reason")
	AssertEq(sample.items[6532], "relevant", "the relevant reason")
	AssertEq(sample.items[19019], "viewed", "the viewed reason")

	-- The same three items, written by Agio: requested, relevant (in the Favorites buy list) and viewed on three days.
	local HW, HS = Agio.HistoryWanted, Agio.HistoryStore
	local today = HS.TodayKey()
	HW.MarkRequested("i:2589")
	Agio.db.shoppingLists = {}
	Agio.MODULES.BuyLists.AddItem(Agio.MODULES.BuyLists.FavoriteList(), 6532)
	for _, d in ipairs({ today, today - 1, today - 2 }) do
		HW.MarkViewed("i:19019", d)
	end
	local wanted = HW.Write()
	AssertEq(wanted.version, sample.version, "the same version")
	AssertEq(wanted.items[2589], sample.items[2589], "the same reason for the requested item")
	AssertEq(wanted.items[6532], sample.items[6532], "the same reason for the relevant item")
	AssertEq(wanted.items[19019], sample.items[19019], "the same reason for the viewed item")
	for id, reason in pairs(wanted.items) do
		AssertTrue(type(id) == "number" and id == math.floor(id), "the key is an integer id: " .. tostring(id))
		AssertTrue(reason == "requested" or reason == "relevant" or reason == "viewed", "a known reason: " .. tostring(reason))
	end
end)
end
