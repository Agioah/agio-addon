-- Offline tests for the price download preference (AgioDB.priceDownload, Core/PriceDownload.lua): its defaults, the presets of
-- the Welcome, the downloaded ranges, the memory estimate, the validation with its warn log, the write through
-- Agio.Config, the 14D and 60D chart series (one point per day within the window) and the Data page block (shown only
-- with Agio Sync, its toggles write the houses). Loaded by tests/run.lua:
--   assert(loadfile("../tests/price_download.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PD = Agio.PriceDownload
	local PE = Agio.PriceEngine
	local Stub = assert(loadfile("../tests/fixtures/config_window_stub.lua"))()
	assert(PD and PE and Agio.Config and Agio.ConfigSchema, "price_download: the core modules must load first")

	local function Near(actual, expected, msg)
		AssertTrue(math.abs(actual - expected) < 0.001, msg .. " (" .. tostring(actual) .. " ~ " .. tostring(expected) .. ")")
	end

	local function Fresh()
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
	end

	local function CT(key, ...)
		return Agio.UI.ConfigText(key, ...)
	end

	-- ---------------------------------------------------------------------------
	-- The value, its presets and the downloaded ranges
	-- ---------------------------------------------------------------------------

	Test("Price download: the default is the Light preset (7D, own items, no Blackwater, not the other faction)", function()
		local d = PD.Defaults()
		AssertEq(d.version, 1, "version 1")
		AssertEq(d.historyRange, "7D", "7D")
		AssertEq(d.historyItems, "own", "own items")
		AssertEq(d.houses.neutral, false, "Blackwater is not downloaded by default")
		AssertEq(d.houses.other, false, "the other faction is not downloaded")
		local schema = Agio.ConfigSchema.BY_KEY.priceDownload
		AssertTrue(schema ~= nil, "priceDownload is declared in the schema")
		AssertEq(schema.kind, Agio.Enums.ConfigKind.TABLE, "a table preference")
		AssertEq(schema.page, Agio.Enums.ConfigPage.DATA, "edited on the Data page")
		AssertTrue(PD.Defaults() ~= PD.Defaults(), "each call returns a fresh table")
	end)

	Test("Price download: the Welcome presets are Light (the default), Recommended and Full, and only they match", function()
		local light = PD.Preset("light")
		AssertEq(light.historyRange, "7D", "Light is 7D")
		AssertEq(light.historyItems, "own", "Light is own items")
		AssertEq(light.houses.neutral, false, "Light has no Blackwater")
		AssertEq(light.houses.other, false, "Light has no other faction")
		local rec = PD.Preset("recommended")
		AssertEq(rec.historyRange, "30D", "Recommended is 30D")
		AssertEq(rec.houses.neutral, true, "Recommended has Blackwater")
		local full = PD.Preset("full")
		AssertEq(full.historyRange, "90D", "Full is 90D")
		AssertEq(full.historyItems, "all", "Full is all items")
		AssertEq(full.houses.neutral and full.houses.other, true, "Full has both extra houses")
		AssertEq(PD.Preset("unknown"), nil, "an unknown preset is nil")
		AssertTrue(PD.IsPreset(PD.Defaults(), "light"), "the default is the Light preset")
		AssertEq(PD.IsPreset(PD.Defaults(), "recommended"), false, "the default is not Recommended")
		AssertEq(PD.IsPreset(full, "full"), true, "a preset is its own preset")
		AssertEq(PD.PRESET_ORDER[1], "light", "Light is the first card")
		AssertEq(PD.PRESET_ORDER[3], "full", "Full is the last card")
	end)

	Test("Price download: a chart range is downloaded when it is not longer than historyRange", function()
		AssertEq(PD.RangeDownloaded("30D", "14D"), true, "14D inside 30D")
		AssertEq(PD.RangeDownloaded("30D", "30D"), true, "30D inside 30D")
		AssertEq(PD.RangeDownloaded("30D", "60D"), false, "60D is longer than 30D")
		AssertEq(PD.RangeDownloaded("7D", "14D"), false, "14D is longer than 7D")
		AssertEq(PD.RangeDownloaded("90D", "1D"), true, "1D inside 90D")
		AssertEq(PD.RangeDownloaded("none", "1D"), false, "none downloads no range")
		AssertEq(PD.RangeDownloaded("nope", "1D"), false, "an unknown historyRange downloads nothing")
	end)

	-- ---------------------------------------------------------------------------
	-- The memory estimate
	-- ---------------------------------------------------------------------------

	Test("Price download: the estimate is the measured constants, in MB, and rounds for the window", function()
		local cost = PD.COST
		AssertEq(cost.ownPricesMB, 1.4, "own faction prices 1.4 MB")
		AssertEq(cost.neutralPricesMB, 0.7, "Blackwater 0.7 MB")
		AssertEq(cost.otherPricesMB, 1.4, "the other faction 1.4 MB")
		AssertEq(cost.allItems, 7800, "all items: 7,800")
		AssertEq(cost.ownItems, 500, "own items: 500")
		local function History(items, points)
			return items * (cost.itemKB + points * cost.pointKB) / 1024
		end

		-- Recommended: own prices + Blackwater + 30D (48 hourly points and 30 daily) for 500 items.
		Near(PD.EstimateMB(PD.Preset("recommended")), 1.4 + 0.7 + History(500, 78), "Recommended estimate")
		local rec = PD.EstimateParts(PD.Preset("recommended"))
		Near(rec.pricesMB, 2.1, "Recommended current prices: own and Blackwater")
		Near(rec.historyMB, History(500, 78), "Recommended history part")
		local recRounded = PD.EstimateRoundedParts(PD.Preset("recommended"))
		AssertEq(recRounded.pricesMB, 2, "Recommended shows ~2 MB of current prices")
		AssertEq(recRounded.historyBelowMB, true, "its history is below 1 MB: it reads <1 MB")
		-- Light: own prices + 7D (48 points) for 500 items.
		AssertEq(PD.EstimateRoundedParts(PD.Preset("light")).pricesMB, 1, "Light shows ~1 MB of current prices")
		-- Full: the three houses + 90D (48 + 90 points) for every item with data.
		Near(PD.EstimateMB(PD.Preset("full")), 1.4 + 0.7 + 1.4 + History(7800, 138), "Full estimate")
		local full = PD.EstimateRoundedParts(PD.Preset("full"))
		AssertEq(full.pricesMB, 3, "Full shows ~3 MB of current prices")
		AssertEq(full.historyMB, 5, "Full shows ~5 MB of history")
		AssertEq(full.historyBelowMB, false, "Full history is a whole number of MB, not <1 MB")
		-- Only the own faction, no history: the own prices alone, and no history at all (0 MB, not <1 MB).
		local none = { historyRange = "none", historyItems = "own", houses = { neutral = false, other = false } }
		AssertEq(PD.EstimateRoundedParts(none).pricesMB, 1, "no history costs the own prices only")
		AssertEq(PD.EstimateRoundedParts(none).historyMB, 0, "no history shows 0 MB")
		AssertEq(PD.EstimateRoundedParts(none).historyBelowMB, false, "no history is not <1 MB")
		-- 1D with all items: 24 hourly points per item.
		Near(PD.EstimateMB({ historyRange = "1D", historyItems = "all", houses = { neutral = false, other = false } }),
			1.4 + History(7800, 24), "1D with all items")
		Near(PD.EstimateParts({ historyRange = "1D", historyItems = "all", houses = { neutral = false, other = false } }).historyMB,
			History(7800, 24), "1D with all items: the history part")
		-- A choice that is not valid is estimated with its defaults (Light: own and no Blackwater, 7D of own items).
		AssertEq(PD.EstimateRoundedParts(nil).pricesMB, 1, "no choice estimates the default")
		AssertEq(PD.EstimateRoundedParts(nil).historyBelowMB, true, "the default history is below 1 MB")
	end)

	-- ---------------------------------------------------------------------------
	-- Validation and the write through Agio.Config
	-- ---------------------------------------------------------------------------

	Test("Price download: an invalid value falls back to its default and is logged as warn", function()
		local warns = {}
		local prevLog = Agio.Log
		Agio.Log = function(level, mod, evt, msg, data, ...)
			if evt == "priceDownload.invalid" then
				warns[#warns + 1] = { level = level, field = data and data.field }
			end
			return prevLog(level, mod, evt, msg, data, ...)
		end
		local ok, err = pcall(function()
			local clean = PD.Sanitize({ historyRange = "9Y", historyItems = "some", houses = { neutral = "yes", other = true } })
			AssertEq(clean.historyRange, "7D", "an unknown range is the default (Light)")
			AssertEq(clean.historyItems, "own", "an unknown item scope is the default")
			AssertEq(clean.houses.neutral, false, "a non-boolean house is the default (Light: neutral off)")
			AssertEq(clean.houses.other, true, "a valid house is kept")
			AssertEq(#warns, 3, "one warn per invalid field")
			AssertEq(warns[1].level, "warn", "logged as warn")

			local none = PD.Sanitize(nil)
			AssertEq(none.historyRange, "7D", "a missing value is the default (Light)")
			AssertEq(PD.Sanitize("junk").historyItems, "own", "a value that is not a table is the default")
			AssertEq(#warns, 4, "a value that is not a table is logged once")

			local partial = PD.Sanitize({ historyRange = "14D" })
			AssertEq(partial.historyRange, "14D", "a valid range is kept")
			AssertEq(partial.houses.neutral, false, "a missing house takes its default (Light)")
			AssertEq(#warns, 4, "a missing field is not a warn")
		end)
		Agio.Log = prevLog
		if not ok then error(err, 0) end
	end)

	Test("Price download: Config writes it to AgioDB and reads it back, validated", function()
		Fresh()
		Agio.Config.Set("priceDownload", { historyRange = "60D", historyItems = "all", houses = { neutral = false, other = true } })
		local got = Agio.Config.Get("priceDownload")
		AssertEq(got.historyRange, "60D", "60D is read back")
		AssertEq(got.historyItems, "all", "all items is read back")
		AssertEq(got.houses.neutral, false, "neutral off is read back")
		AssertEq(Agio.db.priceDownload.historyRange, "60D", "the value is written to AgioDB (the SavedVariables file)")
		Agio.Config.Set("priceDownload", { historyRange = "bogus" })
		AssertEq(Agio.Config.Get("priceDownload").historyRange, "7D", "a bad value written through Config is validated to the default (Light)")
		Fresh()
		AssertEq(Agio.Config.Get("priceDownload").historyRange, "7D", "a fresh profile has the default (Light)")
	end)

	-- ---------------------------------------------------------------------------
	-- The 14D and 60D chart series: one point per day with a reading, inside the window
	-- ---------------------------------------------------------------------------

	Test("Chart: 14D and 60D are daily series, one point per day with a reading inside their window", function()
		Fresh()
		local today = Agio.HistoryStore.TodayKey()
		TestPricebookHistory.Set(TestAddonNs, {
			[88201] = {
				hourly = {},
				daily = {
					{ key = today - 1, lowest = 800, typical = 900 },
					{ key = today - 20, lowest = 700, typical = 750 },
					{ key = today - 45, lowest = 650, typical = 680 },
					{ key = today - 70, lowest = 600, typical = 620 },
				},
			},
		})
		local savedHistory = Agio.History365
		Agio.History365 = nil
		local ok, err = pcall(function()
			local s14 = PE.GetSeries("i:88201", "14D", today)
			AssertEq(#s14, 1, "14D holds only the day inside its 14 days")
			AssertEq(s14[1].typical, 900, "14D keeps yesterday's typical")

			local s60 = PE.GetSeries("i:88201", "60D", today)
			AssertEq(#s60, 3, "60D holds the three days inside its 60 days")
			for _, pt in ipairs(s60) do
				AssertTrue(pt.at >= today - 60 and pt.at <= today, "every 60D point is inside the window")
			end
			AssertEq(s60[3].typical, 900, "60D keeps the newest day last")
			AssertEq(s60[1].typical, 680, "60D keeps the oldest day inside the window first")
		end)
		Agio.History365 = savedHistory
		TestPricebookHistory.Clear(TestAddonNs)
		if not ok then error(err, 0) end
	end)

	-- ---------------------------------------------------------------------------
	-- The Data page block: shown only with Agio Sync; its toggles write the houses
	-- ---------------------------------------------------------------------------

	local function LoadFresh(path)
		local chunk, err = loadfile(path)
		assert(chunk, "cannot load " .. path .. ": " .. tostring(err))
		return chunk()
	end

	-- Opens the window with the stand-in client; `syncPresent` decides whether Agio Sync is present (the pricebook status).
	local function WithDataPage(syncPresent, fn)
		Stub.InstallClient()
		Stub.Reset()
		local prevStatus = _G.TestAddonNs.PricebookClientStatus
		if syncPresent then
			_G.TestAddonNs.PricebookClientStatus = { state = "running", last_sync_unix = _G.time() }
		else
			_G.TestAddonNs.PricebookClientStatus = nil
		end
		Fresh()
		local ok, err = pcall(function()
			for _, file in ipairs({ "ConfigStrings", "ConfigTooltips", "ConfigColumns", "ConfigAH", "ConfigMail",
				"ConfigUI", "ConfigData" }) do
				LoadFresh("Agio/UI/Config/" .. file .. ".lua")
			end
			LoadFresh("Agio_Accounting/UI/ConfigAccounting.lua")
			LoadFresh("Agio_Professions/UI/ConfigProfessionsPage.lua")
			LoadFresh("Agio_Deals/UI/ConfigDealsPage.lua")
			LoadFresh("Agio_Farm/UI/ConfigFarmPage.lua")
			LoadFresh("Agio/UI/Config/ConfigGame.lua")
			LoadFresh("Agio/UI/ConfigWindow.lua")
			fn()
		end)
		_G.TestAddonNs.PricebookClientStatus = prevStatus
		Stub.RestoreGlobals()
		Stub.Reset()
		Fresh()
		if not ok then
			error(err, 0)
		end
	end

	-- Opens the configuration window on the Datos page; returns the window frame.
	local function OpenDatos()
		Agio.UI.OpenConfig("test")
		local cfg = Stub.FindFrame("AgioConfigFrame")
		AssertTrue(cfg and cfg:IsShown(), "the configuration window did not open")
		for _, w in ipairs(Stub.Subtree(cfg)) do
			if w._lbl and w._lbl:GetText() == CT("cfg_mod_data") then
				w:Click()
			end
		end
		return cfg
	end

	-- The check box of the row whose label is `text` (the check and the label share the row frame).
	local function RowCheck(root, text)
		local all = Stub.Subtree(root)
		for _, label in ipairs(all) do
			if label.__type == "FontString" and label.GetText and label:GetText() == text and label.__parent then
				for _, w in ipairs(all) do
					if w.__type == "Button" and w.__parent == label.__parent then
						return w
					end
				end
			end
		end
		return nil
	end

	Test("Price download: the Data page shows the block only while Agio Sync is present", function()
		WithDataPage(false, function()
			local cfg = OpenDatos()
			AssertEq(Stub.FindText(cfg, CT("cfg_sec_price_download")), nil, "no price download block without Agio Sync")
		end)
		WithDataPage(true, function()
			local cfg = OpenDatos()
			AssertTrue(Stub.FindText(cfg, CT("cfg_sec_price_download")) ~= nil, "the block is shown with Agio Sync")
		end)
	end)

	Test("Price download: the Data page toggles write the houses through Agio.Config", function()
		WithDataPage(true, function()
			Agio.Config.Set("priceDownload", PD.Preset("recommended"))
			local cfg = OpenDatos()

			-- Blackwater is on in the Recommended preset: one click turns it off, and the table keeps the other values.
			local neutral = RowCheck(cfg, CT("cfg_pd_house_neutral"))
			AssertTrue(neutral ~= nil, "the Blackwater switch exists")
			neutral:Click()
			local v = Agio.Config.Get("priceDownload")
			AssertEq(v.houses.neutral, false, "the Blackwater switch writes houses.neutral")
			AssertEq(v.houses.other, false, "the other faction keeps its value")
			AssertEq(v.historyRange, "30D", "the range keeps its value")

			local other = RowCheck(cfg, CT("cfg_pd_house_other"))
			AssertTrue(other ~= nil, "the other faction switch exists")
			other:Click()
			AssertEq(Agio.Config.Get("priceDownload").houses.other, true, "the other faction switch writes houses.other")

			-- The own faction house is always on: its switch writes nothing.
			local own = RowCheck(cfg, CT("cfg_pd_house_own"))
			AssertTrue(own ~= nil, "the own faction switch exists")
			own:Click()
			AssertEq(Agio.Config.Get("priceDownload").houses.neutral, false, "the own faction switch changes no house")
		end)
	end)
end
