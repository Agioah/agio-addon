-- Offline tests for Agio.Imports, Agio_Import readers (AHDB, Auctionator), and PriceEngine / History365 integration.
local LoadFile = loadfile

return function(ctx)
	local Test, AssertEq, AssertTrue = ctx.Test, ctx.AssertEq, ctx.AssertTrue
	local Imports = Agio.Imports
	local PE = Agio.PriceEngine

	local NOW = 1735500000 -- fixed reference unix timestamp (2024-12-29T19:20:00Z)
	local TODAY = math.floor(NOW / 86400)
	local NOW_HOUR = math.floor(NOW / 3600)

	local function DeepCopy(v)
		if type(v) ~= "table" then
			return v
		end
		local out = {}
		for k, val in pairs(v) do
			out[DeepCopy(k)] = DeepCopy(val)
		end
		return out
	end

	local function DeepEqual(a, b)
		if a == b then
			return true
		end
		if type(a) ~= "table" or type(b) ~= "table" then
			return false
		end
		for k, v in pairs(a) do
			if not DeepEqual(v, b[k]) then
				return false
			end
		end
		for k in pairs(b) do
			if a[k] == nil then
				return false
			end
		end
		return true
	end

	local function LoadAhdbReader()
		assert(LoadFile("Agio_Import/Readers/Ahdb.lua"))()
	end

	local function LoadAuctionatorReader()
		assert(LoadFile("Agio_Import/Readers/Auctionator.lua"))()
	end

	local function LoadTsmReader()
		assert(LoadFile("Agio_Import/Readers/TradeSkillMaster.lua"))()
	end

	-- Runs body with isolated globals, fixed clock, US Normal Horde character, clean stores, and full restore on exit.
	local function WithEnv(opts, body)
		opts = opts or {}
		local savedGlobals = {
			time = _G.time,
			AuctionDBForeverSaved = rawget(_G, "AuctionDBForeverSaved"),
			Auctionator = rawget(_G, "Auctionator"),
			TSM_API = rawget(_G, "TSM_API"),
			AgioDB = rawget(_G, "AgioDB"),
		}
		local savedGetInstalled = Agio.AddonsAdapter.IsInstalled
		local savedGetEnabled = Agio.AddonsAdapter.IsEnabled
		local savedLoad = Agio.AddonsAdapter.Load
		local savedScope = Agio.MarketProvider.GetActiveRegionRuleset
		local savedPlayerHouse = Agio.AH.PlayerHouseKey
		local savedSeriesId = Agio.TestSeriesId
		local savedUsualGet = Agio.UsualPrice and Agio.UsualPrice.Get
		local savedPriceLatestGet = Agio.PriceLatest and Agio.PriceLatest.Get
		local savedPriceLatestFullScan = Agio.PriceLatest and Agio.PriceLatest.FullScanDay
		local savedHouseLatestGet = Agio.HouseLatest and Agio.HouseLatest.Get
		local savedHouseLatestAbsent = Agio.HouseLatest and Agio.HouseLatest.GetAbsentAt
		local savedHouseLatestFullScan = Agio.HouseLatest and Agio.HouseLatest.GetFullScanAt
		local savedGetItemPrices = Agio.MarketProvider.GetItemPrices
		local savedGetHouseItemPrices = Agio.MarketProvider.GetHouseItemPrices
		local savedGetHistoryPoints = Agio.MarketProvider.GetHistoryPoints
		local savedGetStats = Agio.MarketProvider.GetStats
		local savedHistory365 = Agio.History365

		local installed = opts.installed or {}
		local enabled = opts.enabled or {}
		local loads = {}

		local ok, err = pcall(function()
			_G.time = function() return opts.now or NOW end
			_G.AuctionDBForeverSaved = opts.ahdb
			_G.Auctionator = opts.auctionator
			_G.TSM_API = opts.tsmApi
			Agio.ClearLog()
			Imports.ResetForTests()

			Agio.AddonsAdapter.IsInstalled = function(folder)
				return installed[folder] == true
			end
			Agio.AddonsAdapter.IsEnabled = function(folder)
				return enabled[folder] == true
			end
			Agio.AddonsAdapter.Load = function(folder)
				loads[#loads + 1] = folder
				return true
			end
			Agio.MarketProvider.GetActiveRegionRuleset = function()
				return opts.scope or "us.normal"
			end
			Agio.AH.PlayerHouseKey = function()
				return opts.ownHouse
			end
			if opts.ownHouse == nil and not opts.noOwnHouse then
				Agio.AH.PlayerHouseKey = function() return "horde" end
			end
			Agio.TestSeriesId = opts.seriesId or "us.normal.horde"
			Agio.MarketProvider.GetItemPrices = function() return nil end
			Agio.MarketProvider.GetHouseItemPrices = function() return nil end
			Agio.MarketProvider.GetHistoryPoints = function() return nil end
			Agio.MarketProvider.GetStats = function() return { rows = 0 } end
			if Agio.PriceLatest then
				Agio.PriceLatest.Get = function() return nil end
				Agio.PriceLatest.FullScanDay = function() return nil end
			end
			if Agio.HouseLatest then
				Agio.HouseLatest.Get = function() return nil, nil end
				Agio.HouseLatest.GetAbsentAt = function() return nil end
				Agio.HouseLatest.GetFullScanAt = function() return nil end
			end
			if Agio.UsualPrice then
				Agio.UsualPrice.Get = function() return nil, 0 end
			end

			body({ loads = loads })
		end)

		_G.time = savedGlobals.time
		_G.AuctionDBForeverSaved = savedGlobals.AuctionDBForeverSaved
		_G.Auctionator = savedGlobals.Auctionator
		_G.TSM_API = savedGlobals.TSM_API
		_G.AgioDB = savedGlobals.AgioDB
		Agio.AddonsAdapter.IsInstalled = savedGetInstalled
		Agio.AddonsAdapter.IsEnabled = savedGetEnabled
		Agio.AddonsAdapter.Load = savedLoad
		Agio.MarketProvider.GetActiveRegionRuleset = savedScope
		Agio.AH.PlayerHouseKey = savedPlayerHouse
		Agio.TestSeriesId = savedSeriesId
		Agio.MarketProvider.GetItemPrices = savedGetItemPrices
		Agio.MarketProvider.GetHouseItemPrices = savedGetHouseItemPrices
		Agio.MarketProvider.GetHistoryPoints = savedGetHistoryPoints
		Agio.MarketProvider.GetStats = savedGetStats
		Agio.History365 = savedHistory365
		if Agio.PriceLatest then
			Agio.PriceLatest.Get = savedPriceLatestGet
			Agio.PriceLatest.FullScanDay = savedPriceLatestFullScan
		end
		if Agio.HouseLatest then
			Agio.HouseLatest.Get = savedHouseLatestGet
			Agio.HouseLatest.GetAbsentAt = savedHouseLatestAbsent
			Agio.HouseLatest.GetFullScanAt = savedHouseLatestFullScan
		end
		if Agio.UsualPrice then
			Agio.UsualPrice.Get = savedUsualGet
		end
		Imports.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	Test("Import: none installed does not load Agio_Import and leaves results unchanged", function()
		WithEnv({}, function(env)
			Imports.Start()
			AssertEq(#env.loads, 0, "Agio_Import must not load when no addon is installed")
			AssertEq(Imports.IsActive(), false, "no reader active")
			AssertEq(#Imports.Sources(), 0, "no sources")
			local pe = PE.GetPrice("i:1001", TODAY)
			AssertEq(pe.lowest, nil, "no lowest")
			AssertEq(pe.typical, nil, "no typical")
			AssertEq(pe.lowestFrom, nil, "no lowestFrom")
		end)
	end)

	Test("Import: installed but disabled does not load Agio_Import", function()
		WithEnv({
			installed = { AuctionDB = true, Auctionator = true, Agio_Import = true },
			enabled = { Agio_Import = true },
		}, function(env)
			Imports.Start()
			AssertEq(#env.loads, 0, "disabled addons must not trigger load")
			AssertEq(Imports.IsDetected("ahdb"), false, "ahdb not detected")
			AssertEq(Imports.IsDetected("auctionator"), false, "auctionator not detected")
			AssertEq(Imports.Register("ahdb", { Read = function() return nil end }), false, "register refuses undetected key")
			AssertEq(Imports.Register("unknown", { Read = function() return nil end }), false, "register refuses unknown key")
		end)
	end)

	Test("Import: AHDB detected loads Agio_Import once per session", function()
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
		}, function(env)
			Imports.Start()
			Imports.Start()
			AssertEq(#env.loads, 1, "Agio_Import loaded exactly once")
			AssertEq(env.loads[1], "Agio_Import", "loaded Agio_Import")
			AssertEq(Imports.IsDetected("ahdb"), true, "ahdb detected")
			AssertEq(Imports.IsDetected("auctionator"), false, "auctionator not detected")
			LoadAhdbReader()
			AssertEq(Imports.IsActive(), true, "ahdb reader active")
			AssertEq(Imports.Sources()[1], "AHDB", "source name is AHDB")
		end)
	end)

	Test("Import: AHDB reads own and neutral house, ignores other ruleset, 0 values, and suffixes", function()
		local ahdb = {
			houses = {
				["na-forever-pve Horde"] = {
					items = {
						[1001] = string.format("%d,100,250,5 %d,120,300,7", NOW - 7200, NOW - 3600),
						[1002] = string.format("%d,0,450,3", NOW - 3600), -- lowest 0 = none, median only
						[1003] = string.format("%d,0,0,0", NOW - 3600),   -- all zero = no price
					},
					daily = {
						[1004] = string.format("%d,500,600,10,4", NOW - 86400 * 2),
					},
				},
				["na-forever-pvp Horde"] = {
					items = {
						[1005] = string.format("%d,9999,8888,1", NOW - 60),
					},
				},
				["na-forever-pve Neutral"] = {
					items = {
						[1006] = string.format("%d,700,900,4", NOW - 1800),
					},
				},
			},
		}
		local snapshot = DeepCopy(ahdb)
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
			ahdb = ahdb,
		}, function()
			LoadAhdbReader()
			-- Own house: newest scan token wins
			local p1 = PE.GetPrice("i:1001", TODAY)
			AssertEq(p1.lowest, 120, "last scan lowest")
			AssertEq(p1.lowestSource, "import", "lowest source is import")
			AssertEq(p1.typical, 300, "median goes to typical")
			AssertEq(p1.typicalSource, "import", "typical source is import")
			AssertEq(p1.source, "import", "source is import")
			AssertEq(p1.lowestFrom, "AHDB", "lowestFrom is AHDB")
			AssertEq(p1.typicalFrom, "AHDB", "typicalFrom is AHDB")
			AssertEq(p1.lowestAgeSec, 3600, "exact age for AHDB")
			AssertEq(p1.longTerm, nil, "longTerm never imported")
			AssertEq(p1.demand, nil, "demand never imported")

			-- Median only: never becomes lowest
			local p2 = PE.GetPrice("i:1002", TODAY)
			AssertEq(p2.lowest, nil, "median must never become lowest")
			AssertEq(p2.typical, 450, "median goes to typical")
			AssertEq(p2.typicalSource, "import", "typical source is import")

			-- All zeros: no price
			local p3 = PE.GetPrice("i:1003", TODAY)
			AssertEq(p3.lowest, nil, "0 lowest ignored")
			AssertEq(p3.typical, nil, "0 median ignored")
			AssertEq(p3.source, "none", "no imported price -> none")

			-- Daily fallback when items has no entry
			local p4 = PE.GetPrice("i:1004", TODAY)
			AssertEq(p4.lowest, 500, "daily fallback lowest")
			AssertEq(p4.typical, 600, "daily fallback typical")

			-- Other ruleset is ignored
			local p5 = PE.GetPrice("i:1005", TODAY)
			AssertEq(p5.lowest, nil, "other ruleset must not be read")

			-- Neutral house
			local qn = PE.GetHouseQuote("i:1006", "neutral")
			AssertTrue(qn ~= nil, "neutral quote exists")
			AssertEq(qn.lowest, 700, "neutral lowest")
			AssertEq(qn.typical, 900, "neutral typical")
			AssertEq(qn.typicalFrom, "AHDB", "neutral typicalFrom")

			local hp = PE.GetHousePrices("i:1006")
			AssertTrue(hp.neutral ~= nil, "neutral house price exists")
			AssertEq(hp.neutral.source, "import", "neutral house price source")

			-- Suffix key ignored
			AssertEq(Imports.Get("horde", "i:1001:42"), nil, "suffix key returns nil")
			-- Saved table untouched
			AssertTrue(DeepEqual(ahdb, snapshot), "AHDB saved table must not be mutated")
		end)
	end)

	Test("Import: own reading, Sync row, and desktop-app row each beat import", function()
		local ahdb = {
			houses = {
				["na-forever-pve Horde"] = {
					items = {
						[2001] = string.format("%d,100,200,5", NOW - 60),
					},
				},
			},
		}
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
			ahdb = ahdb,
		}, function()
			LoadAhdbReader()
			-- Own reading wins lowest
			Agio.HouseLatest.Get = function(h, k)
				if h == "horde" and k == "i:2001" then
					return 90, NOW - 3600
				end
				return nil, nil
			end
			local pScan = PE.GetPrice("i:2001", TODAY)
			AssertEq(pScan.lowest, 90, "own reading beats import even when older")
			AssertEq(pScan.lowestSource, "scan", "lowestSource stays scan")
			AssertEq(pScan.typical, 200, "import still fills empty typical")
			AssertEq(pScan.typicalSource, "import", "typicalSource is import")

			-- A reading of the player too old to be used does not hide the imported lowest
			Agio.HouseLatest.Get = function() return 90, NOW - 20 * 86400 end
			local pOld = PE.GetPrice("i:2001", TODAY)
			AssertEq(pOld.lowest, 100, "imported lowest used when the own reading is older than 14 days")
			AssertEq(pOld.lowestFrom, "AHDB", "and it says where it comes from")

			-- Sync row wins both lowest and typical
			Agio.HouseLatest.Get = function() return nil, nil end
			Agio.MarketProvider.GetItemPrices = function(k)
				if k == "i:2001" then
					return { lowest = 150, typical = 350, asOfHour = NOW_HOUR - 5, source = "provider" }
				end
				return nil
			end
			local pSync = PE.GetPrice("i:2001", TODAY)
			AssertEq(pSync.lowest, 150, "Sync row beats import")
			AssertEq(pSync.lowestSource, "provider", "lowestSource is provider")
			AssertEq(pSync.typical, 350, "Sync typical beats import")
			AssertEq(pSync.typicalSource, "provider", "typicalSource is provider")
			AssertEq(pSync.typicalFrom, nil, "typicalFrom nil when Sync wins")

			-- Desktop-app row wins
			Agio.MarketProvider.GetItemPrices = function(k)
				if k == "i:2001" then
					return { lowest = 160, typical = 360, asOfHour = NOW_HOUR - 5, fromApp = true, source = "app" }
				end
				return nil
			end
			local pApp = PE.GetPrice("i:2001", TODAY)
			AssertEq(pApp.lowest, 160, "desktop-app row beats import")
			AssertEq(pApp.typical, 360, "desktop-app typical beats import")
			AssertEq(pApp.lowestFrom, nil, "lowestFrom nil when app wins")
		end)
	end)

	Test("Import: older than 14 days, future > 1 day, and absence after import are ignored", function()
		local ahdb = {
			houses = {
				["na-forever-pve Horde"] = {
					items = {
						[3001] = string.format("%d,100,200,5", NOW - 86400 * 15), -- 15 days old
						[3002] = string.format("%d,100,200,5", NOW + 86400 * 2),  -- 2 days in future
						[3003] = string.format("%d,100,200,5", NOW - 7200),       -- older than absence
					},
				},
			},
		}
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
			ahdb = ahdb,
		}, function()
			LoadAhdbReader()
			AssertEq(PE.GetPrice("i:3001", TODAY).lowest, nil, "15-day-old import ignored")
			AssertEq(PE.GetPrice("i:3001", TODAY).typical, nil, "15-day-old typical ignored")
			AssertEq(Imports.Get("horde", "i:3002"), nil, "future > 1 day ignored")

			Agio.HouseLatest.GetAbsentAt = function(h, k)
				if h == "horde" and k == "i:3003" then
					return NOW - 3600
				end
				return nil
			end
			local q = PE.GetHouseQuote("i:3003", "horde")
			AssertTrue(q ~= nil, "quote still returned for typical")
			AssertEq(q.lowest, nil, "lowest suppressed by later absence")
			AssertEq(q.noListings, true, "noListings true when absent after import")
			AssertEq(q.typical, 200, "median still available")
		end)
	end)

	Test("Import: bad format disables reader with one warn and prices continue", function()
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
			ahdb = { houses = "not-a-table" },
		}, function()
			LoadAhdbReader()
			local p1 = PE.GetPrice("i:4001", TODAY)
			local p2 = PE.GetPrice("i:4001", TODAY)
			AssertEq(p1.lowest, nil, "no crash on bad format")
			AssertEq(p2.lowest, nil, "subsequent call still works")
			AssertEq(Imports.IsActive(), false, "reader disabled after format error")
			local warns = 0
			for _, rec in ipairs(Agio.GetLogs()) do
				if rec.level == "warn" and rec.module == "imports" and rec.event == "reader.disabled" then
					warns = warns + 1
				end
			end
			AssertEq(warns, 1, "exactly one warn logged")
		end)
	end)

	Test("Import (#255 point 10): malformed AHDB item entry is skipped with one warn and reader stays active", function()
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
			ahdb = {
				houses = {
					["na-forever-pve Horde"] = {
						items = {
							[4101] = "not_a_valid_token",
							[4102] = 12345,
							[4103] = string.format("%d,250,300,5", NOW - 3600),
						},
					},
				},
			},
		}, function()
			LoadAhdbReader()
			AssertEq(PE.GetPrice("i:4101", TODAY).lowest, nil, "bad token entry skipped")
			AssertEq(PE.GetPrice("i:4102", TODAY).lowest, nil, "non-string entry skipped")
			AssertEq(PE.GetPrice("i:4103", TODAY).lowest, 250, "valid neighbour entry still reads")
			AssertEq(Imports.IsActive(), true, "AHDB reader stays active after bad item entries")
			local warns = 0
			for _, rec in ipairs(Agio.GetLogs()) do
				if rec.level == "warn" and rec.module == "imports" and rec.event == "ahdb.entry.malformed" then
					warns = warns + 1
				end
			end
			AssertEq(warns, 1, "exactly one malformed-entry warn logged per session")
		end)
	end)

	Test("Import (#255 point 11): GetPrice reads Agio.Imports.Get at most once per call", function()
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
			ahdb = {
				houses = {
					["na-forever-pve Horde"] = {
						items = {
							[4201] = string.format("%d,300,400,6", NOW - 3600),
						},
					},
				},
			},
		}, function()
			LoadAhdbReader()
			local realGet = Imports.Get
			local calls = 0
			Imports.Get = function(h, k)
				calls = calls + 1
				return realGet(h, k)
			end
			local ok, p = pcall(function() return PE.GetPrice("i:4201", TODAY) end)
			Imports.Get = realGet
			if not ok then
				error(p, 0)
			end
			AssertEq(p.lowest, 300, "returns imported lowest")
			AssertEq(calls, 1, "Imports.Get called exactly once during GetPrice")
		end)
	end)

	Test("Import: Auctionator ignores Agio bridge, reads dates/own house only, never sets median", function()
		local scanDay0 = (TODAY - 100) * 86400 -- 100 days before today at 00:00 UTC
		local todayRaw = math.floor((NOW - scanDay0) / 86400)
		local historyCalls = 0
		local atData = {
			Constants = { SCAN_DAY_0 = scanDay0 },
			Database = {
				GetPrice = function(_, dbKey)
					if dbKey == "5001" then return 222 end
					return nil
				end,
				GetPriceAge = function(_, dbKey)
					if dbKey == "5001" then return 2 end
					return nil
				end,
				GetPriceHistory = function(_, dbKey)
					historyCalls = historyCalls + 1
					if dbKey == "5001" then
						return {
							{ rawDay = todayRaw, minSeen = 222, maxSeen = 333, available = 9 },
							{ rawDay = todayRaw - 2, minSeen = 180, maxSeen = 250, available = 4 },
						}
					end
					return {}
				end,
			},
		}
		local snapshot = {
			Constants = { SCAN_DAY_0 = scanDay0 },
		}
		-- 1. Agio bridge surface without Database is ignored
		WithEnv({
			installed = { Auctionator = true, Agio_Import = true },
			enabled = { Auctionator = true, Agio_Import = true },
			auctionator = { API = { v1 = { _isAgioBridge = true } } },
		}, function()
			LoadAuctionatorReader()
			AssertEq(Imports.Get("horde", "i:5001"), nil, "Agio bridge surface must not be read")
		end)

		-- 2. Real Auctionator database
		WithEnv({
			installed = { Auctionator = true, Agio_Import = true },
			enabled = { Auctionator = true, Agio_Import = true },
			auctionator = atData,
		}, function()
			LoadAuctionatorReader()
			AssertEq(Imports.Get("neutral", "i:5001"), nil, "Auctionator answers own house only")
			local row = Imports.Get("horde", "i:5001")
			AssertTrue(row ~= nil, "own house row returned")
			AssertEq(row.lowest, 222, "Auctionator price")
			AssertEq(row.median, nil, "Auctionator never sets median")
			AssertEq(row.quantity, nil, "Auctionator Read has no quantity")
			AssertEq(row.houseUncertain, true, "houseUncertain marked true")
			AssertEq(historyCalls, 0, "Read must not call GetPriceHistory")

			local q = PE.GetHouseQuote("i:5001", "horde")
			AssertEq(q.lowestSource, "import", "quote lowestSource is import")
			AssertEq(q.lowestAgeSec, nil, "Auctionator uses day age only (no exact sec)")
			AssertEq(q.lowestAgeDays, 2, "Auctionator day age is 2")

			local pts = Imports.GetPoints("horde", "i:5001")
			AssertTrue(pts ~= nil, "Auctionator points returned")
			AssertEq(#pts.hourly, 0, "Auctionator points are daily only")
			AssertEq(#pts.daily, 2, "two daily points")
			AssertTrue(pts.daily[1].key < pts.daily[2].key, "daily points ascending")
			AssertEq(pts.daily[1].lowest, 180, "older day lowest")
			AssertEq(pts.daily[1].typical, nil, "Auctionator daily typical nil")
			AssertEq(pts.daily[1].quantity, 4, "older day quantity")
			AssertEq(historyCalls, 1, "ReadPoints calls GetPriceHistory once")
			AssertEq(atData.Constants.SCAN_DAY_0, snapshot.Constants.SCAN_DAY_0, "Constants untouched")
		end)
	end)

	Test("Import: newest addon wins, tie goes to AHDB", function()
		local scanDay0 = NOW - 10 * 86400
		local ahdb = {
			houses = {
				["na-forever-pve Horde"] = {
					items = {
						[6001] = string.format("%d,100,200,5", NOW - 2 * 86400), -- older than Auctionator
						[6002] = string.format("%d,111,222,5", NOW - 7200), -- the same day as Auctionator
					},
				},
			},
		}
		local at = {
			Constants = { SCAN_DAY_0 = scanDay0 },
			Database = {
				GetPrice = function(_, dbKey)
					if dbKey == "6001" then return 300 end
					if dbKey == "6002" then return 333 end
					return nil
				end,
				GetPriceAge = function(_, dbKey)
					if dbKey == "6001" or dbKey == "6002" then return 0 end
					return nil
				end,
				GetPriceHistory = function() return {} end,
			},
		}
		WithEnv({
			installed = { AuctionDB = true, Auctionator = true, Agio_Import = true },
			enabled = { AuctionDB = true, Auctionator = true, Agio_Import = true },
			ahdb = ahdb,
			auctionator = at,
		}, function()
			LoadAhdbReader()
			LoadAuctionatorReader()
			local r1 = Imports.Get("horde", "i:6001")
			AssertEq(r1.lowestFrom, "Auctionator", "newer Auctionator wins the lowest")
			AssertEq(r1.median, 200, "and the median of AHDB is kept")
			AssertEq(r1.medianFrom, "AHDB", "with its own source")
			AssertEq(r1.medianAt, NOW - 2 * 86400, "and its own date")
			AssertEq(r1.lowest, 300, "Auctionator value")

			local r2 = Imports.Get("horde", "i:6002")
			AssertEq(r2.lowestFrom, "AHDB", "the same day goes to AHDB")
			AssertEq(r2.lowest, 111, "AHDB value")
		end)
	end)

	Test("Import: GetMarketValue respects GetUsualPrice and GetMarketStock respects FullScanDay", function()
		local ahdb = {
			houses = {
				["na-forever-pve Horde"] = {
					items = {
						[7001] = string.format("%d,100,500,12", NOW - 3600),
					},
				},
			},
		}
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
			ahdb = ahdb,
		}, function()
			LoadAhdbReader()
			-- No usual price -> GetMarketValue returns imported median
			local mv1 = PE.GetMarketValue("i:7001")
			AssertEq(mv1, 500, "imported median returned when no usual price")

			-- With usual price -> GetMarketValue returns nil
			Agio.UsualPrice.Get = function() return 480, 5 end
			local mv2 = PE.GetMarketValue("i:7001")
			AssertEq(mv2, nil, "imported median suppressed when usual price exists")

			-- Stock fallback when no player quantity and FullScanDay is nil
			local qty, age = PE.GetMarketStock("i:7001", TODAY)
			AssertEq(qty, 12, "imported quantity returned")
			AssertEq(age, 0, "imported quantity age in days")

			-- FullScanDay present -> no imported quantity
			Agio.PriceLatest.FullScanDay = function() return TODAY end
			local qty2 = PE.GetMarketStock("i:7001", TODAY)
			AssertEq(qty2, nil, "imported quantity suppressed when FullScanDay exists")
		end)
	end)

	Test("Import: charts fill only empty fields, set lowestFrom/typicalFrom, and never average across sources", function()
		local h1 = NOW_HOUR - 2
		local h2 = NOW_HOUR - 1
		local d1 = TODAY - 3
		local d2 = TODAY - 2
		local ahdb = {
			houses = {
				["na-forever-pve Horde"] = {
					items = {
						[8001] = string.format("%d,100,200,4 %d,150,250,6", h1 * 3600 + 60, h2 * 3600 + 60),
					},
					daily = {
						[8001] = string.format("%d,80,180,3,2 %d,90,190,5,2", d1 * 86400 + 60, d2 * 86400 + 60),
					},
				},
			},
		}
		WithEnv({
			installed = { AuctionDB = true, Agio_Import = true },
			enabled = { AuctionDB = true, Agio_Import = true },
			ahdb = ahdb,
		}, function()
			LoadAhdbReader()
			-- 1D: without History365, h1 has pricebook typical only -> import fills lowest only
			Agio.History365 = nil
			Agio.MarketProvider.GetHistoryPoints = function(k)
				if k == "i:8001" then
					return {
						hourly = { { key = h1, lowest = nil, typical = 999 } },
						daily = { { key = d1, lowest = 50, typical = nil } },
					}
				end
				return nil
			end

			local s1d = PE.GetSeries("i:8001", "1D", TODAY, NOW_HOUR)
			local pt1, pt2 = nil, nil
			for i = 1, #s1d do
				if s1d[i].at == h1 then pt1 = s1d[i] end
				if s1d[i].at == h2 then pt2 = s1d[i] end
			end
			AssertTrue(pt1 ~= nil and pt2 ~= nil, "1D slots present")
			AssertEq(pt1.typical, 999, "pricebook typical preserved")
			AssertEq(pt1.typicalFrom, nil, "pricebook typical has no typicalFrom")
			AssertEq(pt1.lowest, 100, "import fills empty lowest")
			AssertEq(pt1.lowestFrom, "AHDB", "filled lowest carries lowestFrom")
			AssertEq(pt2.lowest, 150, "import fills empty hour lowest")
			AssertEq(pt2.typical, 250, "import fills empty hour typical")
			AssertEq(pt2.lowestFrom, "AHDB", "empty hour lowestFrom")
			AssertEq(pt2.typicalFrom, "AHDB", "empty hour typicalFrom")

			-- 7D: never average imported typical with pricebook typical in the same bucket
			local s7d = PE.GetSeries("i:8001", "7D", TODAY, NOW_HOUR)
			local foundBucket = nil
			for i = 1, #s7d do
				if s7d[i].typical ~= nil then
					foundBucket = s7d[i]
				end
			end
			AssertTrue(foundBucket ~= nil, "7D bucket has reading")
			-- In bucket containing h1 (pricebook typical 999) and h2 (import typical 250), only non-imported avg is used
			local has999 = false
			for i = 1, #s7d do
				if s7d[i].typical == 999 then
					has999 = true
					AssertEq(s7d[i].typicalFrom, nil, "bucket typical must not average with import")
				end
			end
			AssertTrue(has999, "7D bucket preserves non-imported typical without averaging")

			-- 30D fallback: d1 keeps pricebook lowest (50) and gets imported typical (180), d2 from daily, TODAY rolled up from scans
			local s30d = PE.GetSeries("i:8001", "30D", TODAY, NOW_HOUR)
			AssertEq(#s30d, 3, "three daily points (d1, d2, and TODAY rolled up from hourly scans)")
			AssertEq(s30d[1].at, d1, "d1 first")
			AssertEq(s30d[1].lowest, 50, "pricebook lowest preserved")
			AssertEq(s30d[1].lowestFrom, nil, "no lowestFrom on pricebook value")
			AssertEq(s30d[1].typical, 180, "import fills empty typical")
			AssertEq(s30d[1].typicalFrom, "AHDB", "typicalFrom set on imported typical")
			AssertEq(s30d[2].at, d2, "d2 second")
			AssertEq(s30d[2].lowest, 90, "import fills empty day lowest")
			AssertEq(s30d[2].lowestFrom, "AHDB", "lowestFrom set on d2")
			AssertEq(s30d[2].typicalFrom, "AHDB", "typicalFrom set on d2")
			AssertEq(s30d[3].at, TODAY, "TODAY rolled up from scans")
			AssertEq(s30d[3].lowest, 100, "TODAY rollup min lowest")
			AssertEq(s30d[3].lowestFrom, "AHDB", "lowestFrom set on TODAY")
			AssertEq(s30d[3].typicalFrom, "AHDB", "typicalFrom set on TODAY")
		end)
	end)

	Test("Import (#230): TradeSkillMaster returns dated own-house lowest/median only, ignores bridge, respects age/absence/AHDB/call cap", function()
		local savedDlTime = Agio.MarketProvider.GetExternalDownloadTime
		local tsmValues = {
			DBMinBuyout = 1000,
			DBMarket = 1500,
			DBHistorical = 1400,
			DBRegionSoldPerDay = 12.5,
		}
		-- 1. Agio bridge surface is ignored
		WithEnv({
			installed = { TradeSkillMaster = true, Agio_Import = true },
			enabled = { TradeSkillMaster = true, Agio_Import = true },
			tsmApi = {
				_isAgioBridge = true,
				GetCustomPriceValue = function(src) return tsmValues[src] end,
			},
		}, function()
			LoadTsmReader()
			AssertEq(Imports.Get("horde", "i:9001"), nil, "TSM bridge must be ignored")
		end)

		-- 2. Real TSM_API surface with a valid desktop-app date
		WithEnv({
			installed = { TradeSkillMaster = true, Agio_Import = true },
			enabled = { TradeSkillMaster = true, Agio_Import = true },
			tsmApi = {
				GetCustomPriceValue = function(src, itemStr)
					if itemStr == "i:9001" then
						return tsmValues[src]
					end
					return nil
				end,
			},
		}, function()
			Agio.MarketProvider.GetExternalDownloadTime = function() return NOW - 3600 end
			LoadTsmReader()
			AssertEq(Imports.Get("neutral", "i:9001"), nil, "TSM answers own house only")
			local row = Imports.Get("horde", "i:9001")
			AssertTrue(row ~= nil, "TSM house row returned")
			AssertEq(row.lowest, 1000, "DBMinBuyout -> lowest")
			AssertEq(row.lowestFrom, "TradeSkillMaster", "lowestFrom is TradeSkillMaster")
			AssertEq(row.median, 1500, "DBMarket -> median")
			AssertEq(row.medianFrom, "TradeSkillMaster", "medianFrom is TradeSkillMaster")
			-- Later Full Scan without the item suppresses the imported lowest (B2)
			Agio.HouseLatest.GetAbsentAt = function(h, k)
				if h == "horde" and k == "i:9001" then return NOW - 60 end
				return nil
			end
			local qAbs = PE.GetHouseQuote("i:9001", "horde")
			AssertEq(qAbs and qAbs.lowest, nil, "later Full Scan absence suppresses TSM lowest")
			Agio.MarketProvider.GetExternalDownloadTime = savedDlTime
		end)

		-- 2b. B2: 20 days old data gives no house quote lowest; no date gives no house quote and lets AHDB of yesterday win
		WithEnv({
			installed = { TradeSkillMaster = true, Agio_Import = true },
			enabled = { TradeSkillMaster = true, Agio_Import = true },
			tsmApi = {
				GetCustomPriceValue = function(src, itemStr)
					if itemStr == "i:9002" then return tsmValues[src] end
					return nil
				end,
			},
		}, function()
			Agio.MarketProvider.GetExternalDownloadTime = function() return NOW - 20 * 86400 end
			LoadTsmReader()
			local qOld = PE.GetHouseQuote("i:9002", "horde")
			AssertEq(qOld and qOld.lowest, nil, "20-day-old TSM data must not produce a house quote lowest")
			Agio.MarketProvider.GetExternalDownloadTime = savedDlTime
		end)

		WithEnv({
			installed = { AuctionDB = true, TradeSkillMaster = true, Agio_Import = true },
			enabled = { AuctionDB = true, TradeSkillMaster = true, Agio_Import = true },
			ahdb = {
				houses = {
					["na-forever-pve Horde"] = {
						items = {
							[9003] = string.format("%d,700,800,40", NOW - 86400),
						},
					},
				},
			},
			tsmApi = {
				GetCustomPriceValue = function(src, itemStr)
					if itemStr == "i:9003" then return tsmValues[src] end
					return nil
				end,
			},
		}, function()
			Agio.MarketProvider.GetExternalDownloadTime = function() return 0 end
			LoadAhdbReader()
			LoadTsmReader()
			AssertEq(Imports.Get("horde", "i:9003").lowest, 700, "AHDB of yesterday wins over undated TSM")
			AssertEq(Imports.Get("horde", "i:9003").quantity, 40, "AHDB quantity preserved")
			AssertEq(Imports.Get("horde", "i:9003").lowestFrom, "AHDB", "source is AHDB")
			Agio.MarketProvider.GetExternalDownloadTime = savedDlTime
		end)
	end)

	-- The real adapter answers here (WithEnv replaces its readers): the app's file dates the house, the addon's API has the item.
	-- body(calls): the API calls so far, as "source item".
	local function WithRealAdapter(downloadTime, body)
		local Bridge = Agio.MarketProvider
		local real = {}
		for _, name in ipairs({ "GetItemPrices", "GetHouseItemPrices" }) do
			real[name] = Bridge[name]
		end
		local savedCurrent, savedLoaded = Agio.Characters.GetCurrent, _G.IsAddOnLoaded
		local savedRules, savedAddOns, savedCVar = _G.C_GameRules, _G.C_AddOns, _G.GetCVar
		local calls = {}
		WithEnv({
			installed = { TradeSkillMaster = true, Agio_Import = true },
			enabled = { TradeSkillMaster = true, Agio_Import = true },
			tsmApi = {
				GetCustomPriceValue = function(src, itemStr)
					calls[#calls + 1] = src .. " " .. itemStr
					return ({ DBMinBuyout = 1000, DBMarket = 1500, DBHistorical = 1400, DBRegionSoldPerDay = 12.5 })[src]
				end,
			},
		}, function()
			for name, fn in pairs(real) do
				Bridge[name] = fn
			end
			_G.C_GameRules, _G.C_AddOns = nil, nil
			_G.IsAddOnLoaded = function() return false end
			_G.GetCVar = function(name) return name == "Portal" and "US" or nil end
			Agio.Characters.GetCurrent = function() return { faction = "Horde", realm = "Normal" } end
			Bridge.ResetForTests()
			local ok, err = pcall(function()
				if downloadTime then
					Bridge.IngestExternalAppData("AUCTIONDB_NON_COMMODITY_DATA", "Normal-Horde", "return {downloadTime=" .. downloadTime
						.. ",fields={\"itemString\",\"minBuyout\"},data={{9100,6U}}}") -- 222 in base 32
				end
				LoadTsmReader()
				body(calls)
			end)
			Agio.Characters.GetCurrent, _G.IsAddOnLoaded, _G.GetCVar = savedCurrent, savedLoaded, savedCVar
			_G.C_GameRules, _G.C_AddOns = savedRules, savedAddOns
			Bridge.ResetForTests()
			if not ok then
				error(err, 0)
			end
		end)
	end

	Test("Import (#230): the main price takes the other addon's price only with a date of at most 14 days", function()
		for _, case in ipairs({
			{ name = "no date" }, { name = "20 days", days = 20 }, { name = "1 day", days = 1, lowest = 1000, typical = 1500, file = 222 },
		}) do
			WithRealAdapter(case.days and NOW - case.days * 86400, function()
				local pe = PE.GetPrice("i:9101", TODAY)
				AssertEq(pe.lowest, case.lowest, case.name .. ": the lowest")
				AssertEq(pe.typical, case.typical, case.name .. ": the market value")
				AssertEq(pe.lowestAgeDays, case.lowest and case.days or nil, case.name .. ": the age")
				AssertEq(pe.lowestFrom, case.lowest and "TradeSkillMaster" or nil, case.name .. ": through the reader of every source")
				AssertEq(pe.longTerm, nil, case.name .. ": nothing else of the addon")
				local quote = PE.GetHouseQuote("i:9101", "horde")
				AssertEq(quote and quote.lowest, case.lowest, case.name .. ": the quote of the house says the same")
				AssertEq(PE.GetPrice("i:9100", TODAY).lowest, case.file, case.name .. ": the item of the app's file")
			end)
		end
	end)

	Test("Import (#230): one price asks the other addon 3 times, and once when its prices have no date", function()
		WithRealAdapter(NOW - 3600, function(calls)
			AssertEq(PE.GetPrice("i:9101", TODAY).lowest, 1000, "the price of the addon")
			table.sort(calls)
			AssertEq(table.concat(calls, ", "), "DBMarket i:9101, DBMinBuyout i:9101, DBRegionSoldPerDay i:9101",
				"the lowest, the market value and the demand, each once")
		end)
		WithRealAdapter(nil, function(calls)
			PE.GetPrice("i:9101", TODAY)
			AssertEq(table.concat(calls, ", "), "DBRegionSoldPerDay i:9101", "with no date only the demand is asked for")
		end)
	end)
end
