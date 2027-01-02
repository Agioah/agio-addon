-- Offline tests of the Disenchant window (#203): Core/DisenchantPlanner.lua, UI/DisenchantButton.lua,
-- UI/DisenchantWindow.lua and Core/Disenchant.lua ExpectedMaterials. Covers safety exclusions, equal-item identity checks
-- (GUID, bag/slot, link, stack, locked), every blocked state, session tracking, combat lockdown
-- refusal on protected attributes, and zero-cost closed state. Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Planner = Agio.DisenchantPlanner
	local Button = Agio.UI and Agio.UI.DisenchantButton
	local Window = Agio.UI and Agio.UI.DisenchantWindow
	local Disenchant = Agio.Disenchant
	local Catalog = Agio.ItemCatalog

	local function ReadyState(overrides)
		local s = {
			hasEnchanting = true,
			skillRank = 225,
			inCombat = false,
			bagsFull = false,
			lootOpen = false,
			isCasting = false,
		}
		if overrides then
			for k, v in pairs(overrides) do
				s[k] = v
			end
		end
		return s
	end

	local function Item(overrides)
		local it = {
			bag = 0,
			slot = 1,
			itemID = 800001,
			itemGUID = "Item-1-1",
			link = "item:800001",
			name = "Test Green Armor",
			quality = 2,
			icon = 134400,
			stackCount = 1,
			isLocked = false,
		}
		if overrides then
			for k, v in pairs(overrides) do
				it[k] = v
			end
		end
		return it
	end

	local function WithMocks(cfg, fn)
		local origIsDe = Catalog.IsDisenchantable
		local origDescribe = Disenchant.Describe
		local origExpected = Disenchant.ExpectedMaterials
		local origRef = Agio.PriceEngine.GetReference
		local origCombat = _G.InCombatLockdown

		Catalog.IsDisenchantable = function(id)
			if cfg.ineligible and cfg.ineligible[id] then
				return false, "class", nil
			end
			local q = (cfg.qualities and cfg.qualities[id]) or 2
			return true, nil, { quality = q, itemLevel = 45, classID = 4 }
		end
		Disenchant.Describe = function(id)
			local val = cfg.deValue and cfg.deValue[id]
			local req = (cfg.reqSkill and cfg.reqSkill[id]) or 100
			if val == nil then
				return { state = "nodata", value = nil, count = 0, skill = { required = req, player = 225 } }
			end
			return { state = "estimated", value = val, count = 0, skill = { required = req, player = 225 } }
		end
		Disenchant.ExpectedMaterials = function(id)
			local rows = cfg.expected and cfg.expected[id]
			if rows then
				return rows, "estimated"
			end
			return { { material = 11175, chance = 0.8, min = 1, max = 2, price = 40000 } }, "estimated"
		end
		Agio.PriceEngine.GetReference = function(key)
			local id = tonumber(tostring(key):match("^i:(%d+)$"))
			return cfg.ahValue and id and cfg.ahValue[id] or nil
		end
		if cfg.inCombat ~= nil then
			_G.InCombatLockdown = function() return cfg.inCombat end
		end

		local ok, err = pcall(fn)
		Catalog.IsDisenchantable = origIsDe
		Disenchant.Describe = origDescribe
		Disenchant.ExpectedMaterials = origExpected
		Agio.PriceEngine.GetReference = origRef
		_G.InCombatLockdown = origCombat
		if not ok then
			error(err, 0)
		end
	end

	Test("disenchant window: planner filters unsafe items and sorts highest gain first", function()
		WithMocks({
			deValue = {
				[800001] = 50000, -- gain +20000
				[800002] = 90000, -- gain +60000 (first)
				[800003] = 20000, -- worth more at AH (30000) -> excluded
				[800004] = 80000, -- epic -> excluded
				[800005] = 80000, -- equipment set -> excluded
				[800006] = 80000, -- hidden -> excluded
			},
			ahValue = {
				[800001] = 30000,
				[800002] = 30000,
				[800003] = 30000,
				[800004] = 10000,
				[800005] = 10000,
				[800006] = 10000,
			},
			qualities = { [800004] = 4 },
		}, function()
			local bags = {
				Item({ slot = 1, itemID = 800001, itemGUID = "G1", name = "Low Gain" }),
				Item({ slot = 2, itemID = 800002, itemGUID = "G2", name = "High Gain" }),
				Item({ slot = 3, itemID = 800003, itemGUID = "G3", name = "AH Better" }),
				Item({ slot = 4, itemID = 800004, itemGUID = "G4", name = "Epic", quality = 4 }),
				Item({ slot = 5, itemID = 800005, itemGUID = "G5", name = "Set Piece" }),
				Item({ slot = 6, itemID = 800006, itemGUID = "G6", name = "Hidden" }),
			}
			local plan = Planner.BuildPlan(bags, {
				state = ReadyState(),
				equipmentSet = { ["0:5"] = true },
				hidden = { [800006] = true },
			})
			AssertEq(#plan.items, 2, "only two safe profitable items remain")
			AssertEq(plan.items[1].itemID, 800002, "highest gain is first")
			AssertEq(plan.items[2].itemID, 800001, "lower gain is second")
			AssertEq(plan.excluded.ahHigher, 1, "AH-better item excluded")
			AssertEq(plan.excluded.epic, 1, "epic excluded")
			AssertEq(plan.excluded.equipmentSet, 1, "equipment set excluded")
			AssertEq(plan.excluded.hidden, 1, "hidden item excluded")
			AssertEq(plan.hiddenCount, 1, "hidden count reported")
			AssertTrue(plan.canDisenchant, "disenchant allowed")
			AssertEq(plan.target.itemID, 800002, "target is first row")
		end)
	end)

	Test("disenchant window: equal items keep separate rows with distinct GUIDs", function()
		WithMocks({
			deValue = { [800001] = 50000 },
			ahValue = { [800001] = 10000 },
		}, function()
			local bags = {
				Item({ bag = 0, slot = 1, itemID = 800001, itemGUID = "COPY-A", name = "Same Bracers" }),
				Item({ bag = 0, slot = 2, itemID = 800001, itemGUID = "COPY-B", name = "Same Bracers" }),
			}
			local plan = Planner.BuildPlan(bags, { state = ReadyState() })
			AssertEq(#plan.items, 2, "both copies listed separately")
			AssertEq(plan.items[1].itemGUID, "COPY-A", "first copy selected first")
			AssertEq(plan.items[2].itemGUID, "COPY-B", "second copy remains next")
		end)
	end)

	Test("disenchant window: VerifyTarget catches moved, sold, replaced, swapped, stack-changed and locked items", function()
		local planned = Item({ bag = 0, slot = 3, itemID = 800001, itemGUID = "GUID-ORIG", link = "item:800001:1", stackCount = 1, isLocked = false })
		local ok, reason = Planner.VerifyTarget(Item({ bag = 0, slot = 3, itemID = 800001, itemGUID = "GUID-ORIG", link = "item:800001:1", stackCount = 1 }), planned)
		AssertTrue(ok, "exact match passes")
		AssertEq(reason, nil, "no reason on match")

		ok, reason = Planner.VerifyTarget(nil, planned)
		AssertTrue(not ok, "sold/missing fails")
		AssertEq(reason, "missing", "missing reason")

		ok, reason = Planner.VerifyTarget(Item({ bag = 1, slot = 3, itemID = 800001, itemGUID = "GUID-ORIG", link = "item:800001:1" }), planned)
		AssertTrue(not ok, "moved fails")
		AssertEq(reason, "moved", "moved reason")

		ok, reason = Planner.VerifyTarget(Item({ bag = 0, slot = 3, itemID = 800099, itemGUID = "GUID-ORIG", link = "item:800001:1" }), planned)
		AssertTrue(not ok, "replaced item fails")
		AssertEq(reason, "item_changed", "item_changed reason")

		ok, reason = Planner.VerifyTarget(Item({ bag = 0, slot = 3, itemID = 800001, itemGUID = "GUID-OTHER", link = "item:800001:1" }), planned)
		AssertTrue(not ok, "equal item swap fails on GUID mismatch")
		AssertEq(reason, "guid_mismatch", "guid_mismatch reason")

		ok, reason = Planner.VerifyTarget(Item({ bag = 0, slot = 3, itemID = 800001, itemGUID = nil, link = "item:800001:1" }), planned)
		AssertTrue(not ok, "missing live GUID fails when planned had one")
		AssertEq(reason, "guid_mismatch", "guid_mismatch reason when live GUID lost")

		ok, reason = Planner.VerifyTarget(Item({ bag = 0, slot = 3, itemID = 800001, itemGUID = "GUID-ORIG", link = "item:800001:2" }), planned)
		AssertTrue(not ok, "link change fails")
		AssertEq(reason, "link_changed", "link_changed reason")

		ok, reason = Planner.VerifyTarget(Item({ bag = 0, slot = 3, itemID = 800001, itemGUID = "GUID-ORIG", link = "item:800001:1", stackCount = 2 }), planned)
		AssertTrue(not ok, "stack change fails")
		AssertEq(reason, "stack_changed", "stack_changed reason")

		ok, reason = Planner.VerifyTarget(Item({ bag = 0, slot = 3, itemID = 800001, itemGUID = "GUID-ORIG", link = "item:800001:1", isLocked = true }), planned)
		AssertTrue(not ok, "locked/mailed item fails")
		AssertEq(reason, "locked", "locked reason")
	end)

	Test("disenchant window: every blocked state disables disenchanting with its reason", function()
		WithMocks({
			deValue = { [800001] = 50000 },
			ahValue = { [800001] = 10000 },
			reqSkill = { [800001] = 150 },
		}, function()
			local bags = { Item({ slot = 1, itemID = 800001, itemGUID = "G1" }) }
			local cases = {
				{ state = ReadyState({ hasEnchanting = false }), expected = "no_enchanting" },
				{ state = ReadyState({ skillRank = 100 }), expected = "low_skill" },
				{ state = ReadyState({ inCombat = true }), expected = "in_combat" },
				{ state = ReadyState({ bagsFull = true }), expected = "bags_full" },
				{ state = ReadyState({ lootOpen = true }), expected = "loot_open" },
				{ state = ReadyState({ isCasting = true }), expected = "casting" },
			}
			for i = 1, #cases do
				local plan = Planner.BuildPlan(bags, { state = cases[i].state })
				AssertTrue(not plan.canDisenchant, "blocked for " .. cases[i].expected)
				AssertEq(plan.blockedReason, cases[i].expected, "exact reason " .. cases[i].expected)
			end

			local emptyPlan = Planner.BuildPlan({}, { state = ReadyState() })
			AssertEq(emptyPlan.blockedReason, "empty", "empty state")
			AssertTrue(not emptyPlan.canDisenchant, "cannot disenchant when empty")

			local prev = Item({ slot = 1, itemID = 800001, itemGUID = "G-OLD" })
			local uncertainPlan = Planner.BuildPlan(bags, { state = ReadyState(), previousTarget = prev })
			AssertEq(uncertainPlan.blockedReason, "target_uncertain", "GUID swap in same slot marks target uncertain")
			AssertTrue(not uncertainPlan.canDisenchant, "disarmed on uncertain target")
		end)
	end)

	Test("disenchant window: session tracker sums obtained materials and market value", function()
		WithMocks({
			ahValue = { [11175] = 40000, [11137] = 5000 },
		}, function()
			local sess = Planner.NewSession()
			Planner.RecordSession(sess, { [11175] = 1, [11137] = 2 })
			Planner.RecordSession(sess, { [11175] = 2 })
			local summary = Planner.SummarizeSession(sess)
			AssertEq(summary.count, 2, "two disenchants recorded")
			AssertEq(summary.totalValue, 130000, "3x40000 + 2x5000 = 130000")
			AssertTrue(not summary.hasUnpriced, "all materials priced")
		end)
	end)

	Test("disenchant window: DisenchantButton never changes protected attributes in combat", function()
		local attrs = {}
		local attrCalls = 0
		local fakeBtn = {
			_disabled = true,
			_armed = nil,
			_target = nil,
			SetAttribute = function(_, k, v)
				attrCalls = attrCalls + 1
				attrs[k] = v
			end,
			SetAlpha = function() end,
		}
		local target = Item({ bag = 0, slot = 2, itemID = 800001, itemGUID = "G1" })

		WithMocks({ inCombat = true }, function()
			local ok, reason = Button.ApplyTarget(fakeBtn, target)
			AssertTrue(not ok, "refused in combat")
			AssertEq(reason, "in_combat", "in_combat reason")
			AssertEq(attrCalls, 0, "no SetAttribute call during combat")
		end)

		WithMocks({ inCombat = false }, function()
			local ok = Button.ApplyTarget(fakeBtn, target)
			AssertTrue(ok, "armed out of combat")
			AssertEq(attrs.type, "spell", "a spell, never a macro")
			AssertEq(attrs.spell, 13262, "Disenchant by id")
			AssertEq(attrs["target-bag"], 0, "exact bag")
			AssertEq(attrs["target-slot"], 2, "exact slot")
			Button.Clear(fakeBtn, "test")
			AssertEq(attrs.type, nil, "type cleared")
			AssertEq(attrs["target-slot"], nil, "slot cleared")
		end)
	end)

	Test("disenchant window: closed by default with no frame allocated", function()
		Window.ResetForTests()
		AssertTrue(not Window.IsOpen(), "starts closed")
	end)

	Test("disenchant window: random-suffix variant uses its own price and never falls back to the plain item", function()
		WithMocks({
			deValue = {
				[800010] = 50000, -- 5g in materials
				[800011] = 50000, -- 5g in materials
				[800012] = 50000, -- 5g in materials
				[800013] = 50000, -- 5g in materials
				[800014] = 50000, -- 5g in materials
			},
		}, function()
			local origRef = Agio.PriceEngine.GetReference
			local prices = {
				["i:800010"] = 10000,      -- plain: 1g
				["i:800010:1204"] = 5000000, -- variant: 500g (must NOT be disenchanted)
				["i:800011"] = 10000,      -- plain: 1g
				-- i:800011:1205 has NO price (must NOT fall back to plain 1g)
				["i:800012"] = 10000,      -- plain: 1g
				["i:800012:1206"] = 20000, -- variant: 2g (gain +3g, must use 2g not 1g)
				["i:800013"] = 10000,      -- plain: 1g
				["i:800013:-5"] = 5000000, -- negative variant: 500g (must NOT be disenchanted)
				["i:800014"] = 10000,      -- plain: 1g
				-- i:800014:-6 has NO price (must NOT fall back to plain 1g)
			}
			Agio.PriceEngine.GetReference = function(key)
				local norm = Agio.ItemKey.Normalize(key)
				return norm and prices[norm] or nil
			end
			local ok, err = pcall(function()
				local bags = {
					Item({ slot = 1, itemID = 800010, itemGUID = "GS1", link = "|Hitem:800010:0:0:0:0:0:1204:0|h[Valuable Variant]|h", name = "Valuable Variant" }),
					Item({ slot = 2, itemID = 800011, itemGUID = "GS2", link = "|Hitem:800011:0:0:0:0:0:1205:0|h[Unpriced Variant]|h", name = "Unpriced Variant" }),
					Item({ slot = 3, itemID = 800012, itemGUID = "GS3", link = "|Hitem:800012:0:0:0:0:0:1206:0|h[Cheap Variant]|h", name = "Cheap Variant" }),
					Item({ slot = 4, itemID = 800013, itemGUID = "GS4", link = "|Hitem:800013:0:0:0:0:0:-5:0|h[Valuable Neg Variant]|h", name = "Valuable Neg Variant" }),
					Item({ slot = 5, itemID = 800014, itemGUID = "GS5", link = "|Hitem:800014:0:0:0:0:0:-6:0|h[Unpriced Neg Variant]|h", name = "Unpriced Neg Variant" }),
				}
				local plan = Planner.BuildPlan(bags, { state = ReadyState() })
				AssertEq(plan.excluded.ahHigher, 2, "valuable variants (pos + neg) excluded because AH > DE")
				AssertEq(plan.excluded.noPrice, 2, "unpriced variants (pos + neg) excluded without plain fallback")
				AssertEq(#plan.items, 1, "only cheap variant remains")
				AssertEq(plan.items[1].itemID, 800012, "cheap variant is listed")
				AssertEq(plan.items[1].ahValue, 20000, "uses variant AH price (2g), not plain (1g)")
				AssertEq(plan.items[1].diff, 30000, "diff uses variant AH price (5g - 2g = 3g)")
				AssertTrue(plan.canDisenchant and plan.target and plan.target.itemID == 800012, "only cheap variant is targeted")
			end)
			Agio.PriceEngine.GetReference = origRef
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("disenchant window: exact variant pricing holds across real readers while general read keeps blended fallback", function()
		local origIsDe = Catalog.IsDisenchantable
		local origDescribe = Disenchant.Describe
		local origGetCurrent = Agio.Characters.GetCurrent
		local origGetCVar = _G.GetCVar
		local origTime = _G.time
		local origPbGet = Agio.Pricebook.Get
		local now = 1767000000
		local hour = math.floor(now / 3600)
		local dayStr = "!%Y-%m-%d"
		local todayStr = os.date(dayStr, now)
		local P_ID, V_POS_NONE, V_NEG_NONE, V_POS_HI, V_NEG_HI, V_LOW = 800020, 1204, -5, 1205, -6, 1206
		local DE_VAL = 50000 -- 5g

		Catalog.IsDisenchantable = function(id)
			if id == P_ID then
				return true, nil, { quality = 2, itemLevel = 45, classID = 4 }
			end
			return false, "class", nil
		end
		Disenchant.Describe = function(id)
			if id == P_ID then
				return { state = "estimated", value = DE_VAL, count = 0, skill = { required = 100, player = 225 } }
			end
			return { state = "nodata", value = nil, count = 0, skill = { required = 100, player = 225 } }
		end
		Agio.Characters.GetCurrent = function()
			return { faction = "Horde", realm = "Normal" }
		end
		_G.GetCVar = function(name)
			return name == "Portal" and "US" or nil
		end
		_G.time = function()
			return now
		end

		local function CheckPlan(label)
			local bags = {
				Item({ slot = 1, itemID = P_ID, itemGUID = "R1", link = ("|Hitem:%d:0:0:0:0:0:%d:0|h[Pos Unpriced]|h"):format(P_ID, V_POS_NONE), name = "Pos Unpriced" }),
				Item({ slot = 2, itemID = P_ID, itemGUID = "R2", link = ("|Hitem:%d:0:0:0:0:0:%d:0|h[Neg Unpriced]|h"):format(P_ID, V_NEG_NONE), name = "Neg Unpriced" }),
				Item({ slot = 3, itemID = P_ID, itemGUID = "R3", link = ("|Hitem:%d:0:0:0:0:0:%d:0|h[Pos Expensive]|h"):format(P_ID, V_POS_HI), name = "Pos Expensive" }),
				Item({ slot = 4, itemID = P_ID, itemGUID = "R4", link = ("|Hitem:%d:0:0:0:0:0:%d:0|h[Neg Expensive]|h"):format(P_ID, V_NEG_HI), name = "Neg Expensive" }),
				Item({ slot = 5, itemID = P_ID, itemGUID = "R5", link = ("|Hitem:%d:0:0:0:0:0:%d:0|h[Cheap Variant]|h"):format(P_ID, V_LOW), name = "Cheap Variant" }),
			}
			local plan = Planner.BuildPlan(bags, { state = ReadyState() })
			AssertEq(plan.excluded.noPrice, 2, label .. ": pos+neg unpriced excluded")
			AssertEq(plan.excluded.ahHigher, 2, label .. ": pos+neg 500g excluded")
			AssertEq(#plan.items, 1, label .. ": only cheap variant listed")
			AssertEq(plan.items[1].ahValue, 20000, label .. ": exact variant price 2g used")
			AssertEq(plan.items[1].diff, 30000, label .. ": exact gain 3g")
			-- General reads still return the blended plain price (1g)
			local genPos = Agio.PriceEngine.GetReference(("i:%d:%d"):format(P_ID, V_POS_NONE), { market = true })
			local genNeg = Agio.PriceEngine.GetReference(("i:%d:%d"):format(P_ID, V_NEG_NONE), { market = true })
			AssertEq(genPos, 10000, label .. ": general read keeps blended price for pos variant")
			AssertEq(genNeg, 10000, label .. ": general read keeps blended price for neg variant")
		end

		local rawRows = {
			[P_ID] = ("10000,10000,10000,1,1,%d"):format(hour),
			[P_ID .. ":" .. V_POS_HI] = ("5000000,5000000,5000000,1,1,%d"):format(hour),
			[P_ID .. ":" .. V_NEG_HI] = ("5000000,5000000,5000000,1,1,%d"):format(hour),
			[P_ID .. ":" .. V_LOW] = ("20000,20000,20000,1,1,%d"):format(hour),
		}
		local cols = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfHour" }
		local pb = nil
		Agio.Pricebook.Get = function(kind)
			if kind == "active" then
				return pb
			end
			return nil
		end

		local ok, err = pcall(function()
			-- 1) Agio Sync raw pricebook
			Agio.WebPrices.ResetForTests()
			Agio.MarketProvider.ResetForTests()
			Agio.MarketProvider.RefreshScopes()
			pb = { schema_version = 1, series = { region = "us", ruleset = "normal", faction = "horde" }, as_of_date = todayStr, no_value = 0, items = { columns = cols, packed = true, data = rawRows } }
			Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "active" })
			CheckPlan("sync-raw")

			-- 2) Agio Sync compact pricebook
			local packed = assert(Agio.PriceRows.Pack(rawRows, #cols, function() end))
			pb = { schema_version = 1, series = { region = "us", ruleset = "normal", faction = "horde" }, as_of_date = todayStr, no_value = 0, items = { columns = cols, data = packed } }
			Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "active" })
			CheckPlan("sync-compact")

			-- 3) WebPrices download
			pb = nil
			Agio.WebPrices.ResetForTests()
			Agio.MarketProvider.ResetForTests()
			Agio.MarketProvider.RefreshScopes()
			Agio.WebPrices.ApplyScope("us", "normal")
			Agio.WebPrices.Add({
				schema = "agio.web_prices", schema_version = 1, region = "us", ruleset = "normal", faction = "horde",
				as_of_hour = hour, columns = cols, packed = true, items = rawRows,
			})
			Agio.Events.Emit(Agio.Contracts.EVENTS.PRICEBOOK_PUBLISHED, { kind = "web" })
			CheckPlan("web-prices")

			-- 4) Own scan / PriceLatest (plain 1g only, no variant row -> unpriced variants excluded)
			Agio.WebPrices.ResetForTests()
			Agio.MarketProvider.ResetForTests()
			Agio.MarketProvider.RefreshScopes()
			local origLatestDb = Agio.PriceLatest and Agio.PriceLatest.SeriesOf
			local today = math.floor(now / 86400)
			local series = "us.normal.horde"
			Agio.PriceLatest.Reset(series)
			Agio.PriceLatest.Publish(series, "i:" .. P_ID, today, { lowest = 10000, typical = 10000 })
			Agio.PriceLatest.Publish(series, ("i:%d:%d"):format(P_ID, V_LOW), today, { lowest = 20000, typical = 20000 })
			local bags = {
				Item({ slot = 1, itemID = P_ID, itemGUID = "L1", link = ("|Hitem:%d:0:0:0:0:0:%d:0|h[Pos Unpriced]|h"):format(P_ID, V_POS_NONE), name = "Pos Unpriced" }),
				Item({ slot = 2, itemID = P_ID, itemGUID = "L2", link = ("|Hitem:%d:0:0:0:0:0:%d:0|h[Neg Unpriced]|h"):format(P_ID, V_NEG_NONE), name = "Neg Unpriced" }),
				Item({ slot = 3, itemID = P_ID, itemGUID = "L3", link = ("|Hitem:%d:0:0:0:0:0:%d:0|h[Cheap Variant]|h"):format(P_ID, V_LOW), name = "Cheap Variant" }),
			}
			local plan = Planner.BuildPlan(bags, { state = ReadyState() })
			AssertEq(plan.excluded.noPrice, 2, "price-latest: pos+neg unpriced excluded")
			AssertEq(#plan.items, 1, "price-latest: only cheap variant listed")
			AssertEq(plan.items[1].ahValue, 20000, "price-latest: exact variant price 2g used")
			Agio.PriceLatest.Reset(series)
			if origLatestDb then
				Agio.PriceLatest.SeriesOf = origLatestDb
			end

			-- 5) N3: exact = true on another house returns nil when only the plain item exists
			Agio.WebPrices.ResetForTests()
			Agio.MarketProvider.ResetForTests()
			Agio.MarketProvider.RefreshScopes()
			Agio.WebPrices.ApplyScope("us", "normal")
			Agio.WebPrices.Add({
				schema = "agio.web_prices", schema_version = 1, region = "us", ruleset = "normal", faction = "neutral",
				as_of_hour = hour, columns = cols, packed = true,
				items = { [P_ID] = ("10000,10000,10000,1,1,%d"):format(hour) },
			})
			local otherExact = Agio.PriceEngine.GetReference(("i:%d:%d"):format(P_ID, V_POS_NONE), { house = "neutral", market = true, exact = true })
			AssertEq(otherExact, nil, "N3: exact = true on neutral house returns nil when only plain item exists")
			local otherGen = Agio.PriceEngine.GetReference(("i:%d:%d"):format(P_ID, V_POS_NONE), { house = "neutral", market = true })
			AssertEq(otherGen, 10000, "N3: general read on neutral house still returns plain price")
		end)

		Catalog.IsDisenchantable = origIsDe
		Disenchant.Describe = origDescribe
		Agio.Characters.GetCurrent = origGetCurrent
		_G.GetCVar = origGetCVar
		_G.time = origTime
		Agio.Pricebook.Get = origPbGet
		Agio.WebPrices.ResetForTests()
		Agio.MarketProvider.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end)

	Test("disenchant window: N1 excludes non-base and unknown-base item levels while keeping normal green bags", function()
		WithMocks({
			deValue = { [800030] = 50000, [800031] = 50000, [800032] = 50000 },
			ahValue = { [800030] = 10000, [800031] = 10000, [800032] = 10000 },
		}, function()
			local origGet = Catalog.Get
			Catalog.Get = function(id)
				if id == 800030 then return { itemLevel = 45 } end -- base 45
				if id == 800031 then return nil end                 -- base unknown
				return { itemLevel = 45 }
			end
			local ok, err = pcall(function()
				local bags = {
					Item({ slot = 1, itemID = 800030, itemGUID = "L45", link = "item:800030", itemLevel = 45, name = "Base Level Green" }),
					Item({ slot = 2, itemID = 800030, itemGUID = "L60", link = "item:800030", itemLevel = 60, name = "Scaled Level Green" }),
					Item({ slot = 3, itemID = 800031, itemGUID = "LUNK", link = "item:800031", itemLevel = 60, name = "Unknown Base Green" }),
					Item({ slot = 4, itemID = 800032, itemGUID = "LNIL", link = "item:800032", name = "Normal Green Without Override" }),
				}
				local plan = Planner.BuildPlan(bags, { state = ReadyState() })
				AssertEq(plan.excluded.noPrice, 2, "scaled level and unknown base left out as noPrice")
				AssertEq(#plan.items, 2, "base-level green and normal green kept")
				AssertEq(plan.items[1].itemGUID, "L45", "base-level green listed")
				AssertEq(plan.items[2].itemGUID, "LNIL", "normal green without override level listed")
			end)
			Catalog.Get = origGet
			if not ok then
				error(err, 0)
			end
		end)
	end)

	Test("disenchant window: N2 treats missing link as no price and VerifyTarget refuses it", function()
		WithMocks({
			deValue = { [800040] = 50000 },
			ahValue = { [800040] = 10000 },
		}, function()
			local noLink = Item({ slot = 1, itemID = 800040, itemGUID = "NL1", name = "No Link Item" })
			noLink.link = nil
			local emptyLink = Item({ slot = 2, itemID = 800040, itemGUID = "NL2", link = "", name = "Empty Link Item" })
			local plan = Planner.BuildPlan({ noLink, emptyLink }, { state = ReadyState() })
			AssertEq(plan.excluded.noPrice, 2, "missing and empty links counted as noPrice")
			AssertEq(#plan.items, 0, "neither item is listed")

			local live = Item({ slot = 1, itemID = 800040, itemGUID = "NL1", link = "|Hitem:800040:0:0:0:0:0:1204:0|h[Valuable]|h" })
			local ok, reason = Planner.VerifyTarget(live, noLink)
			AssertEq(ok, false, "VerifyTarget refuses target without link")
			AssertEq(reason, "link_changed", "VerifyTarget returns link_changed")
		end)
	end)
end
