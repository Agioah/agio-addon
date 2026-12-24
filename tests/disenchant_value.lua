-- Offline tests of the disenchant value (Core/Disenchant.lua): the DB2 bands, the group key with the full build, the states
-- (ineligible, off, estimated, measured, nodata), the value math with fixed prices, the market-only price, the 20-sample
-- threshold, the rares of the Forever id range (no exclusion any more: they get the reference row, proposal decision 12
-- withdrawn) and the build in the key (decision 15). The client build,
-- Agio.PriceEngine.GetPrice and the catalog records are stand-ins, restored afterwards. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Catalog = Agio.ItemCatalog
	local Disenchant = Agio.Disenchant

	local BUILD = "1.60.1.71139"

	local BASE = { name = "Item", quality = 2, itemLevel = 18, requiredLevel = 0, classID = 4, subclassID = 0,
		equipLoc = "INVTYPE_CHEST", bindType = 0, maxStack = 1, sellPrice = 0, icon = 134400, expansion = 0 }

	local function Rec(fields)
		local rec = {}
		for k, v in pairs(BASE) do rec[k] = v end
		for k, v in pairs(fields or {}) do rec[k] = v end
		return rec
	end

	-- Runs fn with a fixed build, fixed market prices (prices[itemId]) and an empty learning table; restores everything.
	local function WithWorld(build, prices, fn)
		local prevBuildInfo, prevPrice, prevDb = _G.GetBuildInfo, Agio.PriceEngine.GetPrice, _G.AgioDisenchantDB
		local prevItem = _G.C_Item
		_G.GetBuildInfo = function()
			local version, num = build:match("^([%d%.]+)%.(%d+)$")
			if not version then
				return build
			end
			return version, tonumber(num)
		end
		Agio.PriceEngine.GetPrice = function(itemKey)
			local id = tonumber(itemKey:match("^i:(%d+)$"))
			return { typical = prices[id], lowest = nil }
		end
		_G.AgioDisenchantDB = { schema = 1, samples = {} }
		_G.C_Item = { GetItemInfo = function() return nil end }
		Catalog.ResetForTests()
		_G.AgioItemDB = _G.AgioItemDB or { schema = 1, items = {} }
		local ok, err = pcall(fn)
		_G.GetBuildInfo, Agio.PriceEngine.GetPrice, _G.AgioDisenchantDB = prevBuildInfo, prevPrice, prevDb
		_G.C_Item = prevItem
		Catalog.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	local function Store(id, rec)
		_G.AgioItemDB.items[id] = Catalog.Pack(rec)
	end

	-- A stored learning group of the given key with `count` disenchants of one material (min 1, max 3, total units).
	local function Group(key, count, materialId, total)
		_G.AgioDisenchantDB.samples[key] = {
			count = count,
			total = { [materialId] = total },
			seen = { [materialId] = count },
			min = { [materialId] = 1 },
			max = { [materialId] = 3 },
		}
	end

	Test("Disenchant.Band: the DB2 band of an item level by quality, with the edges and no band below the first", function()
		AssertEq(Disenchant.Band(5, 2), "5-15", "level 5 is 5-15")
		AssertEq(Disenchant.Band(15, 2), "5-15", "level 15 is 5-15")
		AssertEq(Disenchant.Band(16, 2), "16-20", "level 16 is 16-20")
		AssertEq(Disenchant.Band(61, 2), "61-99", "level 61 is 61-99")
		AssertEq(Disenchant.Band(99, 3), "61-99", "level 99 rare is 61-99")
		AssertEq(Disenchant.Band(39, 4), nil, "epic level 39 has no band")
		AssertEq(Disenchant.Band(40, 4), "40-45", "epic level 40 is 40-45")
		AssertEq(Disenchant.Band(4, 2), nil, "level 4 has no band")
	end)

	Test("Disenchant.Key: build, classID, quality and band, with the full client build string", function()
		AssertEq(Disenchant.Key(BUILD, 4, 3, "16-20"), "1.60.1.71139:4:3:16-20", "the key carries the full build")
	end)

	Test("Disenchant.Describe: an item that is not disenchantable is ineligible, with no value and no line", function()
		WithWorld(BUILD, {}, function()
			Store(93200, Rec({ equipLoc = "INVTYPE_BODY" }))
			local r = Disenchant.Describe(93200)
			AssertEq(r.state, "ineligible", "a shirt is ineligible")
			AssertEq(r.value, nil, "no value")
		end)
	end)

	Test("Disenchant.Describe: another client build (1.59.x) is off: no value and no line", function()
		WithWorld("1.59.9.60000", {}, function()
			Store(93201, Rec({}))
			AssertEq(Disenchant.Describe(93201).state, "off", "the gate is the 1.60 build line")
		end)
	end)

	Test("Disenchant.Describe: estimated from the reference row with fixed prices, rounded to the nearest copper", function()
		-- Uncommon armor 16-20 (level 18): Strange Dust 75% 2-3, Greater Magic 20% 1-2, Small Glimmering 5% 1.
		local prices = { [10940] = 1000, [10939] = 5000, [10978] = 2000 }
		WithWorld(BUILD, prices, function()
			Store(93202, Rec({ itemLevel = 18 }))
			local r = Disenchant.Describe(93202)
			AssertEq(r.state, "estimated", "the reference row gives an estimate")
			AssertEq(r.count, 0, "no own disenchants yet")
			-- 0.75 * 2.5 * 1000 + 0.20 * 1.5 * 5000 + 0.05 * 1 * 2000 = 1875 + 1500 + 100
			AssertEq(r.value, 3475, "chance x mean quantity x price, summed")
		end)
	end)

	Test("Disenchant.Describe: a material without a market price gives value nil", function()
		local prices = { [10940] = 1000, [10939] = 5000 } -- 10978 has no price
		WithWorld(BUILD, prices, function()
			Store(93203, Rec({ itemLevel = 18 }))
			local r = Disenchant.Describe(93203)
			AssertEq(r.state, "estimated", "still an estimate")
			AssertEq(r.value, nil, "a missing price makes the value unknown")
		end)
	end)

	Test("Disenchant.Describe: below 20 own disenchants the reference stays; at 20 the measured data replaces it", function()
		local prices = { [10940] = 1000, [10939] = 5000, [10978] = 2000 }
		WithWorld(BUILD, prices, function()
			Store(93204, Rec({ itemLevel = 18 }))
			local key = Disenchant.Key(BUILD, 4, 2, "16-20")
			Group(key, 19, 10940, 38)
			AssertEq(Disenchant.Describe(93204).state, "estimated", "19 samples: still the reference")
			Group(key, 20, 10940, 40)
			local r = Disenchant.Describe(93204)
			AssertEq(r.state, "measured", "20 samples: measured")
			AssertEq(r.count, 20, "the group count")
		end)
	end)

	Test("Disenchant.Describe: measured value is total / count x price per material", function()
		local prices = { [10940] = 10 }
		WithWorld(BUILD, prices, function()
			Store(93205, Rec({ itemLevel = 18 }))
			-- A band with rows, measured with 20 disenchants and 40 units of Strange Dust in total: 2 per disenchant.
			Group(Disenchant.Key(BUILD, 4, 2, "16-20"), 20, 10940, 40)
			local r = Disenchant.Describe(93205)
			AssertEq(r.state, "measured", "measured")
			AssertEq(r.value, 20, "(40 / 20) x 10 copper")
		end)
	end)

	Test("Disenchant.Describe: the 61-99 band has its reference row now: estimated below 20 samples, measured at 20", function()
		-- Uncommon armor 61-99: Illusion Dust 75% 2-5, Greater Eternal 20% 2-3, Large Brilliant 5% 1.
		local prices = { [16204] = 1000, [16203] = 2000, [14344] = 4000 }
		WithWorld(BUILD, prices, function()
			Store(93206, Rec({ itemLevel = 70 }))
			local key = Disenchant.Key(BUILD, 4, 2, "61-99")
			Group(key, 19, 16204, 38)
			local r = Disenchant.Describe(93206)
			AssertEq(r.state, "estimated", "19 samples: the reference row of the band")
			AssertEq(r.count, 19, "the count of the group is still reported")
			-- 0.75 * 3.5 * 1000 + 0.20 * 2.5 * 2000 + 0.05 * 1 * 4000 = 2625 + 1000 + 200
			AssertEq(r.value, 3825, "chance x mean quantity x price, summed over the band")
			Group(key, 20, 16204, 40)
			local measured = Disenchant.Describe(93206)
			AssertEq(measured.state, "measured", "20 samples: measured")
			AssertEq(measured.value, 2000, "(40 / 20) x 1000 copper, the only material measured")
		end)
	end)

	Test("Disenchant.Describe: an epic below level 40 has no band and is nodata", function()
		WithWorld(BUILD, {}, function()
			Store(93207, Rec({ quality = 4, itemLevel = 39 }))
			AssertEq(Disenchant.Describe(93207).state, "nodata", "no band: nodata")
		end)
	end)

	Test("Disenchant.Describe: a rare item of the Forever id range gets the reference row, like an uncommon one", function()
		WithWorld(BUILD, { [10978] = 2000 }, function()
			Store(250482, Rec({ quality = 3, itemLevel = 18 }))
			local rare = Disenchant.Describe(250482)
			AssertEq(rare.state, "estimated", "a Forever-id rare gets the reference row")
			AssertEq(rare.value, 2000, "rare armor 16-20: one Small Glimmering Shard of 2000 copper")
			Store(250483, Rec({ quality = 2, itemLevel = 18 }))
			AssertEq(Disenchant.Describe(250483).state, "estimated", "an uncommon item in the same id range is estimated too")
		end)
	end)

	Test("Disenchant.Describe: after a build change the old group is not read; it stays stored", function()
		local prices = { [10940] = 1000, [10939] = 5000, [10978] = 2000 }
		WithWorld(BUILD, prices, function()
			Store(93208, Rec({ itemLevel = 18 }))
			Group(Disenchant.Key(BUILD, 4, 2, "16-20"), 25, 10940, 50)
			AssertEq(Disenchant.Describe(93208).state, "measured", "the old build measures")
			_G.GetBuildInfo = function() return "1.60.1", 80000 end
			local r = Disenchant.Describe(93208)
			AssertEq(r.state, "estimated", "the new build starts from the reference")
			AssertEq(r.count, 0, "no samples of the old build")
			AssertTrue(_G.AgioDisenchantDB.samples[Disenchant.Key(BUILD, 4, 2, "16-20")] ~= nil,
				"the old group stays stored")
		end)
	end)
end
