-- Offline tests of the Enchanting skill needed to disenchant: the public rule by item level (Data/DisenchantYields.lua
-- skillRules, Core/Disenchant.lua RequiredSkill), the skill in Disenchant.Describe with and without Enchanting, the
-- player's rank (Core/PlayerSkills.lua) with a missing or failing profession API, and the error log. The client
-- (GetProfessions, GetProfessionInfo, GetBuildInfo, the price engine, the catalog) is a stand-in, restored afterwards.
-- Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Catalog = Agio.ItemCatalog
	local Disenchant = Agio.Disenchant
	local PlayerSkills = Agio.PlayerSkills

	local ENCHANTING = 333
	local BUILD = "1.60.1.71139"
	local ARMOR_UNCOMMON = 93500
	local ARMOR_RARE = 93501
	local ARMOR_EPIC = 93502

	local BASE = { name = "Item", quality = 2, itemLevel = 18, requiredLevel = 0, classID = 4, subclassID = 0,
		equipLoc = "INVTYPE_CHEST", bindType = 0, maxStack = 1, sellPrice = 0, icon = 134400, expansion = 0 }

	local function Rec(fields)
		local rec = {}
		for k, v in pairs(BASE) do rec[k] = v end
		for k, v in pairs(fields or {}) do rec[k] = v end
		return rec
	end

	-- Runs fn with the client stand-ins: `professions` is a list of { skillLine, rank } (nil: no profession API at all).
	-- Restores every global and the catalog afterwards.
	local function WithClient(opts, fn)
		opts = opts or {}
		local prevGetProfessions, prevGetProfessionInfo = _G.GetProfessions, _G.GetProfessionInfo
		local prevBuild, prevItem, prevPrice = _G.GetBuildInfo, _G.C_Item, Agio.PriceEngine.GetPrice
		local prevDb, prevLog = _G.AgioDisenchantDB, Agio.Log

		_G.GetBuildInfo = function() return "1.60.1", 71139 end
		_G.C_Item = { GetItemInfo = function() return nil end }
		Agio.PriceEngine.GetPrice = function() return {} end
		_G.AgioDisenchantDB = { schema = 1, samples = {} }
		Agio.Log = function() end

		local list = opts.professions
		if opts.getProfessions then
			_G.GetProfessions = opts.getProfessions
			_G.GetProfessionInfo = function() return nil end
		elseif list then
			_G.GetProfessions = function()
				local out = {}
				for i = 1, #list do out[i] = i end
				return unpack(out, 1, #list)
			end
			_G.GetProfessionInfo = function(index)
				local p = list[index]
				return "Profession " .. index, nil, p.rank, 300, 0, 0, p.skillLine, 0
			end
		else
			_G.GetProfessions = nil
			_G.GetProfessionInfo = nil
		end

		Catalog.ResetForTests()
		_G.AgioItemDB = _G.AgioItemDB or { schema = 1, items = {} }
		for id, rec in pairs(opts.records or {}) do
			_G.AgioItemDB.items[id] = Catalog.Pack(rec)
		end

		local ok, err = pcall(fn)

		_G.GetProfessions, _G.GetProfessionInfo = prevGetProfessions, prevGetProfessionInfo
		_G.GetBuildInfo, _G.C_Item, Agio.PriceEngine.GetPrice = prevBuild, prevItem, prevPrice
		_G.AgioDisenchantDB, Agio.Log = prevDb, prevLog
		Catalog.ResetForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- The rule is ascending and non-overlapping per quality, and every row has a non-negative skill.
	Test("Disenchant skill rule: rows are ascending, non-overlapping and only for uncommon, rare and epic", function()
		local rules = Agio.DisenchantYields.skillRules
		AssertEq(rules[1], nil, "no skill rule for grey items")
		for _, quality in ipairs({ 2, 3, 4 }) do
			local list = rules[quality]
			AssertTrue(list ~= nil and #list > 0, "rules for quality " .. quality)
			local previousMax = -1
			for i = 1, #list do
				local lo, hi, skill = list[i][1], list[i][2], list[i][3]
				AssertTrue(lo <= hi, "row " .. i .. " of quality " .. quality .. " is ordered")
				AssertTrue(lo > previousMax, "row " .. i .. " of quality " .. quality .. " does not overlap")
				AssertTrue(skill == 1 or skill % 25 == 0, "a Classic skill value (1, or a multiple of 25)")
				previousMax = hi
			end
		end
	end)

	Test("Disenchant.RequiredSkill uncommon: the public table, edges included (1-20 is 1, 21 is 25, 61 to 99 is 225)", function()
		local cases = { { 1, 1 }, { 5, 1 }, { 15, 1 }, { 16, 1 }, { 20, 1 }, { 21, 25 }, { 25, 25 }, { 26, 50 },
			{ 30, 50 }, { 31, 75 }, { 35, 75 }, { 36, 100 }, { 40, 100 }, { 41, 125 }, { 45, 125 }, { 46, 150 },
			{ 50, 150 }, { 51, 175 }, { 55, 175 }, { 56, 200 }, { 60, 200 }, { 61, 225 }, { 65, 225 }, { 99, 225 } }
		for i = 1, #cases do
			AssertEq(Disenchant.RequiredSkill(cases[i][1], 2), cases[i][2], "uncommon level " .. cases[i][1])
		end
		AssertEq(Disenchant.RequiredSkill(100, 2), nil, "uncommon above 99 has no public row")
	end)

	Test("Disenchant.RequiredSkill rare: 10-25 is 25 (not 1), 9 and below have no row, 97 is the last 225", function()
		local cases = { { 10, 25 }, { 20, 25 }, { 25, 25 }, { 26, 50 }, { 30, 50 }, { 31, 75 }, { 36, 100 },
			{ 41, 125 }, { 46, 150 }, { 51, 175 }, { 56, 200 }, { 60, 200 }, { 61, 225 }, { 97, 225 } }
		for i = 1, #cases do
			AssertEq(Disenchant.RequiredSkill(cases[i][1], 3), cases[i][2], "rare level " .. cases[i][1])
		end
		AssertEq(Disenchant.RequiredSkill(9, 3), nil, "rare level 9 has no public row")
		AssertEq(Disenchant.RequiredSkill(98, 3), nil, "rare 98-99 has no public row")
	end)

	Test("Disenchant.RequiredSkill epic: below 61 the uncommon/rare ladder by item level (40 is 100, 41-45 is 125), 61-95 is 225", function()
		local cases = { { 1, 1 }, { 20, 1 }, { 21, 25 }, { 39, 100 }, { 40, 100 }, { 41, 125 }, { 45, 125 }, { 46, 150 },
			{ 50, 150 }, { 51, 175 }, { 55, 175 }, { 56, 200 }, { 60, 200 }, { 61, 225 }, { 95, 225 } }
		for i = 1, #cases do
			AssertEq(Disenchant.RequiredSkill(cases[i][1], 4), cases[i][2], "epic level " .. cases[i][1])
		end
		AssertEq(Disenchant.RequiredSkill(96, 4), nil, "epic 96 has no public row")
	end)

	Test("Disenchant.RequiredSkill: a grey quality, a missing level or a missing rule table give no skill", function()
		AssertEq(Disenchant.RequiredSkill(20, 1), nil, "grey has no rule")
		AssertEq(Disenchant.RequiredSkill(nil, 2), nil, "a missing item level has no skill")
		AssertEq(Disenchant.RequiredSkill("18", 2), nil, "a text item level has no skill")
		local saved = Agio.DisenchantYields.skillRules
		Agio.DisenchantYields.skillRules = nil
		local ok, skill = pcall(Disenchant.RequiredSkill, 18, 2)
		Agio.DisenchantYields.skillRules = saved
		AssertTrue(ok, "no rule table does not raise")
		AssertEq(skill, nil, "no rule table gives no skill")
	end)

	Test("Disenchant.Describe: the skill is the required level and the player's rank, nil without Enchanting", function()
		WithClient({ records = { [ARMOR_UNCOMMON] = Rec({ itemLevel = 18 }) },
			professions = { { skillLine = 165, rank = 300 }, { skillLine = ENCHANTING, rank = 20 } } }, function()
			local result = Disenchant.Describe(ARMOR_UNCOMMON)
			AssertEq(result.skill.required, 1, "uncommon 18 needs 1")
			AssertEq(result.skill.player, 20, "the player's Enchanting rank")
		end)
		WithClient({ records = { [ARMOR_RARE] = Rec({ quality = 3, itemLevel = 18 }) },
			professions = { { skillLine = 165, rank = 300 } } }, function()
			local result = Disenchant.Describe(ARMOR_RARE)
			AssertEq(result.skill.required, 25, "rare 18 needs 25")
			AssertEq(result.skill.player, nil, "no Enchanting gives no player rank")
		end)
		WithClient({ records = { [ARMOR_EPIC] = Rec({ quality = 4, itemLevel = 42 }) } }, function()
			AssertEq(Disenchant.Describe(ARMOR_EPIC).skill.required, 125, "epic 42 needs 125 (uncommon/rare ladder)")
		end)
	end)

	Test("Disenchant.Describe: no profession API still returns the required skill, with the player's rank unknown", function()
		WithClient({ records = { [ARMOR_UNCOMMON] = Rec({ itemLevel = 40 }) } }, function()
			local result = Disenchant.Describe(ARMOR_UNCOMMON)
			AssertEq(result.skill.required, 100, "uncommon 40 needs 100")
			AssertEq(result.skill.player, nil, "no profession API, no rank")
		end)
	end)

	Test("Disenchant.Describe: an item that cannot be disenchanted has no skill", function()
		WithClient({ records = { [ARMOR_UNCOMMON] = Rec({ equipLoc = "INVTYPE_BODY" }) } }, function()
			local result = Disenchant.Describe(ARMOR_UNCOMMON)
			AssertEq(result.state, "ineligible", "a shirt is not disenchantable")
			AssertEq(result.skill, nil, "no skill for an ineligible item")
		end)
	end)

	Test("PlayerSkills.Rank: the rank of the matching profession; nil when the player does not know it", function()
		WithClient({ professions = { { skillLine = 171, rank = 150 }, { skillLine = ENCHANTING, rank = 75 } } }, function()
			AssertEq(PlayerSkills.Rank(ENCHANTING), 75, "Enchanting rank found by skill line")
			AssertEq(PlayerSkills.Rank(171), 150, "another profession by its line")
			AssertEq(PlayerSkills.Rank(999), nil, "an unknown skill line is nil")
		end)
		WithClient({ professions = { { skillLine = 171, rank = 150 } } }, function()
			AssertEq(PlayerSkills.Rank(ENCHANTING), nil, "no Enchanting learned gives nil")
		end)
		WithClient({ professions = {} }, function()
			AssertEq(PlayerSkills.Rank(ENCHANTING), nil, "no professions at all gives nil")
		end)
	end)

	Test("PlayerSkills.Rank: no profession API returns nil without raising", function()
		WithClient({}, function()
			local ok, rank = pcall(PlayerSkills.Rank, ENCHANTING)
			AssertTrue(ok, "a missing API does not raise")
			AssertEq(rank, nil, "a missing API gives nil")
		end)
	end)

	Test("PlayerSkills.Rank: a failing profession call returns nil and writes one error log entry", function()
		local logged = {}
		WithClient({ getProfessions = function() error("client refused the profession list") end }, function()
			Agio.Log = function(level, mod, evt)
				logged[#logged + 1] = { level = level, mod = mod, evt = evt }
			end
			local ok, rank = pcall(PlayerSkills.Rank, ENCHANTING)
			AssertTrue(ok, "a failing client call does not raise")
			AssertEq(rank, nil, "a failing client call gives nil")
		end)
		AssertEq(#logged, 1, "one error entry")
		AssertEq(logged[1].level, "error", "the entry is an error")
		AssertEq(logged[1].evt, "skills.rank", "the entry names the reader")
	end)
end
