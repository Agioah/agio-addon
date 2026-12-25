-- Offline tests for the shipped item flag table (Agio/Data/ItemIds.lua, made by the wow-forever-kb tool
-- wago-item-ids): the build and the two flag sets, noDisenchant and accountBound. The full id list of the build is a
-- test fixture (tests/fixtures/item_ids.lua), never shipped. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(loadfile("Agio/Data/ItemIds.lua"))()
	local IDS = Agio.ItemIds
	local Fixture = assert(loadfile("../tests/fixtures/item_ids.lua"))()
	local ids = Fixture.ids()

	local inBuild = {}
	for _, id in ipairs(ids) do
		inBuild[id] = true
	end

	local function CountKeys(set)
		local count = 0
		for _ in pairs(set) do
			count = count + 1
		end
		return count
	end

	Test("ItemIds: the shipped table holds only the build and the two flag sets", function()
		AssertEq(IDS.build, "1.60.1.71619", "build of the wago export")
		local allowed = { build = true, noDisenchant = true, accountBound = true }
		for key in pairs(IDS) do
			AssertTrue(allowed[key] == true, "unexpected key " .. tostring(key))
		end
		AssertEq(IDS.order, nil, "no id list is shipped")
		AssertEq(IDS.tiers, nil, "no tiers are shipped")
		AssertEq(IDS.count, nil, "no count is shipped")
		AssertEq(IDS.Decode, nil, "no decoder is shipped")
	end)

	Test("ItemIds: every flag is true and every flagged id belongs to the build", function()
		for _, set in ipairs({ IDS.noDisenchant, IDS.accountBound }) do
			for id, flagged in pairs(set) do
				AssertEq(flagged, true, "value of " .. tostring(id) .. " is true")
				AssertTrue(inBuild[id] == true, "flagged id " .. tostring(id) .. " is in the build")
			end
		end
	end)

	Test("ItemIds: the flag sets have the counts of this build", function()
		AssertEq(CountKeys(IDS.noDisenchant), 2235, "noDisenchant size")
		AssertEq(CountKeys(IDS.accountBound), 33, "accountBound size")
	end)

	Test("ItemIds: 11287 and the items new in this build (266153, 279271) are no-disenchant", function()
		AssertEq(IDS.noDisenchant[11287], true, "11287 is no-disenchant (Flags_0 0x8000)")
		AssertEq(IDS.noDisenchant[266153], true, "266153 is no-disenchant in 1.60.1.71619")
		AssertEq(IDS.noDisenchant[279271], true, "279271 is no-disenchant in 1.60.1.71619")
	end)

	Test("ItemIds: accountBound is not empty", function()
		AssertTrue(next(IDS.accountBound) ~= nil, "the build has account-bound items")
	end)

	Test("ItemIds fixture: the count matches the ids, the ids are positive integers and strictly ascending", function()
		AssertEq(Fixture.build, "1.60.1.71619", "build of the fixture")
		AssertEq(Fixture.count, 32080, "every Item and ItemSparse id of the build")
		AssertEq(#ids, Fixture.count, "count matches the decoded length")
		local previous = 0
		for i, id in ipairs(ids) do
			AssertEq(type(id), "number", "id is a number")
			AssertTrue(id > 0 and id == math.floor(id), "positive integer " .. tostring(id))
			AssertTrue(id > previous, "ascending at position " .. i .. " (" .. tostring(id) .. ")")
			previous = id
		end
	end)

	Test("ItemIds fixture: server-sent gear without a sparse row (7332, 6406) is in the build", function()
		AssertEq(inBuild[7332], true, "7332 is in the build")
		AssertEq(inBuild[6406], true, "6406 is in the build")
	end)
end
