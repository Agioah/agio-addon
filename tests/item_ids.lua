-- Offline tests for the generated item id table (Agio/Data/ItemIds.lua, made by the wow-forever-kb
-- tool wago-item-ids): the decoded fill order, the priority tiers and the two flag sets. Loaded by tests/run.lua,
-- which passes its helpers in. The generator's tier 1 came from an external market dump that the addon no longer
-- bundles, so the tests check the shape of the tiers, not which ids the dump held.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	assert(loadfile("Agio/Data/ItemIds.lua"))()
	local IDS = Agio.ItemIds
	local ordered = IDS.Decode()

	Test("ItemIds: the table reports the build and decodes to exactly count ids", function()
		AssertEq(IDS.build, "1.60.1.71139", "build of the wago export")
		AssertEq(type(IDS.Decode), "function", "decoder present")
		AssertEq(#ordered, IDS.count, "count matches the decoded length")
		AssertEq(IDS.count, 32011, "every Item.csv id of the build")
	end)

	Test("ItemIds: every decoded id is a positive integer and no id repeats", function()
		local seen = {}
		for _, id in ipairs(ordered) do
			AssertEq(type(id), "number", "id is a number")
			AssertTrue(id > 0 and id == math.floor(id), "positive integer " .. tostring(id))
			AssertTrue(seen[id] == nil, "duplicate id " .. tostring(id))
			seen[id] = true
		end
	end)

	Test("ItemIds: tiers add up to count and ascend inside each tier", function()
		local tiers = IDS.tiers
		AssertEq(tiers[1] + tiers[2] + tiers[3], IDS.count, "tier counts add up to count")
		local first = 1
		for tier = 1, 3 do
			local last = nil
			for i = first, first + tiers[tier] - 1 do
				if last then
					AssertTrue(ordered[i] > last, "tier " .. tier .. " ascends at position " .. i)
				end
				last = ordered[i]
			end
			first = first + tiers[tier]
		end
	end)

	Test("ItemIds: tier 1 is not empty", function()
		AssertTrue(IDS.tiers[1] > 0, "tier 1 is not empty")
	end)

	Test("ItemIds: server-sent gear without a sparse row (7332, 6406) is tier 1 or tier 2, never tier 3", function()
		local positions = {}
		for i, id in ipairs(ordered) do positions[id] = i end
		local tier12 = IDS.tiers[1] + IDS.tiers[2]
		for _, id in ipairs({ 7332, 6406 }) do
			local position = positions[id]
			AssertTrue(position ~= nil, tostring(id) .. " is in the list")
			AssertTrue(position <= tier12, tostring(id) .. " is in tier 1 or tier 2 (unknown bonding counts as tier 2)")
		end
	end)

	Test("ItemIds: noDisenchant flags the no-disenchant item 11287 and only listed ids", function()
		AssertEq(IDS.noDisenchant[11287], true, "11287 is no-disenchant (Flags_0 0x8000)")
		local inList = {}
		for _, id in ipairs(ordered) do inList[id] = true end
		for id in pairs(IDS.noDisenchant) do
			AssertTrue(inList[id] == true, "noDisenchant id " .. tostring(id) .. " is in the list")
		end
	end)

	Test("ItemIds: accountBound only holds listed ids", function()
		local inList = {}
		for _, id in ipairs(ordered) do inList[id] = true end
		local count = 0
		for id, flagged in pairs(IDS.accountBound) do
			AssertEq(flagged, true, "accountBound value is true")
			AssertTrue(inList[id] == true, "accountBound id " .. tostring(id) .. " is in the list")
			count = count + 1
		end
		AssertTrue(count > 0, "the build has account-bound items")
	end)
end
