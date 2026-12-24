-- Offline tests of the reference yield table (Data/DisenchantYields.lua): every DB2 band present once, the chances of
-- each row sum to 100, every row names its source, every band has its reference row (the 61-99 bands included, none
-- unverified), the public-source rows (no Forever override, proposal decision 16), the materials and the excluded ids.
-- Loaded by tests/run.lua.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local Y = Agio.DisenchantYields

	local function RowFor(classID, quality, band)
		for i = 1, #Y.rows do
			local r = Y.rows[i]
			if r.classID == classID and r.quality == quality and r.band == band then
				return r
			end
		end
		return nil
	end

	local function Materials(row)
		local ids = {}
		for i = 1, #row.rows do
			ids[#ids + 1] = row.rows[i][1]
		end
		return ids
	end

	Test("DisenchantYields: every DB2 band is present once, 54 entries (classes 2 and 4 x qualities 2-4)", function()
		AssertEq(#Y.rows, 54, "54 DB2 bands")
		local seen = {}
		for i = 1, #Y.rows do
			local r = Y.rows[i]
			local key = r.classID .. ":" .. r.quality .. ":" .. r.band
			AssertEq(seen[key], nil, "band " .. key .. " appears once")
			seen[key] = true
		end
		for _, classID in ipairs({ 2, 4 }) do
			for quality = 2, 4 do
				for _, band in ipairs(Y.bands[quality]) do
					AssertTrue(seen[classID .. ":" .. quality .. ":" .. band], "band " .. classID .. ":" .. quality .. ":" .. band)
				end
			end
		end
		AssertEq(#Y.bands[2], 11, "uncommon has 11 bands")
		AssertEq(#Y.bands[3], 11, "rare has 11 bands")
		AssertEq(#Y.bands[4], 5, "epic has 5 bands")
	end)

	Test("DisenchantYields: every row with rows sums to 100 percent, and every row names its source", function()
		for i = 1, #Y.rows do
			local r = Y.rows[i]
			AssertTrue(type(r.source) == "string" or type(r.unverified) == "string",
				"row " .. r.classID .. ":" .. r.quality .. ":" .. r.band .. " has a source or a reason")
			if r.rows then
				local total = 0
				for j = 1, #r.rows do
					total = total + r.rows[j][2]
					AssertTrue(type(r.source) == "string", "a row with yields names its public source")
				end
				AssertTrue(math.abs(total - 100) < 0.0001, "chances of " .. r.band .. " sum to 100 (got " .. total .. ")")
			end
		end
	end)

	Test("DisenchantYields: every band has a reference row, and no band is marked unverified", function()
		for i = 1, #Y.rows do
			local r = Y.rows[i]
			local name = r.classID .. ":" .. r.quality .. ":" .. r.band
			AssertTrue(type(r.rows) == "table" and #r.rows > 0, "band " .. name .. " has a reference row")
			AssertEq(r.unverified, nil, "band " .. name .. " is not unverified")
		end
	end)

	-- Asserts one reference row of a band: material id, chance (percent) and the quantity range.
	local function ExpectRow(band, index, materialId, chance, min, max)
		local got = band.rows[index]
		local name = band.classID .. ":" .. band.quality .. ":" .. band.band .. " row " .. index
		AssertEq(got[1], materialId, name .. " material")
		AssertEq(got[2], chance, name .. " chance")
		AssertEq(got[3], min, name .. " min")
		AssertEq(got[4], max, name .. " max")
	end

	Test("DisenchantYields: the 61-99 bands have their public rows (uncommon weapon and armor, rare, epic)", function()
		local weapon = RowFor(2, 2, "61-99")
		AssertEq(#weapon.rows, 3, "uncommon weapon 61-99 has three materials")
		ExpectRow(weapon, 1, 16204, 22, 2, 5)
		ExpectRow(weapon, 2, 16203, 75, 2, 3)
		ExpectRow(weapon, 3, 14344, 3, 1, 1)

		local armor = RowFor(4, 2, "61-99")
		AssertEq(#armor.rows, 3, "uncommon armor 61-99 has three materials")
		ExpectRow(armor, 1, 16204, 75, 2, 5)
		ExpectRow(armor, 2, 16203, 20, 2, 3)
		ExpectRow(armor, 3, 14344, 5, 1, 1)

		for _, classID in ipairs({ 2, 4 }) do
			local rare = RowFor(classID, 3, "61-99")
			AssertEq(#rare.rows, 2, "rare " .. classID .. " 61-99 has two materials")
			ExpectRow(rare, 1, 14344, 99.5, 1, 1)
			ExpectRow(rare, 2, 20725, 0.5, 1, 1)

			local epic = RowFor(classID, 4, "61-99")
			AssertEq(#epic.rows, 1, "epic " .. classID .. " 61-99 has one material")
			ExpectRow(epic, 1, 20725, 100, 1, 2)
		end
	end)

	Test("DisenchantYields: uncommon weapon 21-25 and 26-30 use the public Astral essences, no Forever override (decision 16)", function()
		local r = RowFor(2, 2, "21-25")
		AssertEq(Materials(r)[2], 10998, "21-25 essence is Lesser Astral Essence")
		AssertEq(r.rows[2][2], 75, "21-25 essence chance 75")
		r = RowFor(2, 2, "26-30")
		AssertEq(Materials(r)[2], 11082, "26-30 essence is Greater Astral Essence")
		for _, band in ipairs({ "21-25", "26-30" }) do
			for _, id in ipairs(Materials(RowFor(2, 2, band))) do
				AssertTrue(id ~= 10939, "Greater Magic Essence is not in uncommon weapon " .. band)
			end
		end
	end)

	Test("DisenchantYields: uncommon weapon 5-15 uses the public 6-15 weapon row (Lesser Magic 80, Strange Dust 20)", function()
		local r = RowFor(2, 2, "5-15")
		AssertEq(#r.rows, 2, "two materials")
		AssertEq(r.rows[1][1], 10938, "Lesser Magic Essence")
		AssertEq(r.rows[1][2], 80, "80 percent")
		AssertEq(r.rows[2][1], 10940, "Strange Dust")
		AssertEq(r.rows[2][2], 20, "20 percent")
		AssertTrue(r.source:find("6-15", 1, true) ~= nil, "the source names the 6-15 row")
	end)

	Test("DisenchantYields: every material of a row is one of the 24 materials, and the list has 24 ids", function()
		AssertEq(#Y.materials, 24, "24 material ids")
		local known = {}
		for i = 1, #Y.materials do
			known[Y.materials[i]] = true
		end
		for i = 1, #Y.rows do
			local r = Y.rows[i]
			for j = 1, (r.rows and #r.rows or 0) do
				AssertTrue(known[r.rows[j][1]] == true, "material " .. tostring(r.rows[j][1]) .. " is in the list")
				AssertTrue(r.rows[j][3] <= r.rows[j][4], "quantity range is ordered")
			end
		end
		AssertTrue(known[22445] == nil, "Arcane Dust is not used on this build")
	end)

	Test("DisenchantYields: the excluded ids and the Forever gate", function()
		for _, id in ipairs({ 11287, 11288, 11289, 11290, 247789, 249144, 249234, 249232, 249237, 249385 }) do
			AssertEq(Y.excluded[id], true, "excluded " .. id)
		end
		AssertEq(Y.build, "1.60.", "the reference gate is the 1.60 build line")
	end)
end
