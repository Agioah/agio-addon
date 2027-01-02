-- Offline tests of the compact form of the prices (Core/PriceRows.lua, docs/spec/02 "Compact format 1"): the vectors that the
-- addon and Agio Sync share, the example files, thousands of random tables read in both forms, and broken or unknown rows.
-- Loaded by tests/run.lua:
--   assert(loadfile("../tests/price_rows.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local PriceRows, PackedRow, Json = Agio.PriceRows, Agio.PackedRow, Agio.Json
	local COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }

	local function NoStep() end

	local function ReadFile(path)
		local fh = assert(io.open(path, "rb"), "cannot open " .. path)
		local text = fh:read("*a")
		fh:close()
		return text
	end

	local vectors = assert(Json.Decode(ReadFile("../tests/fixtures/compact_format.json")))

	-- JSON has only text keys: the ones that are a number are numbers in the Lua files.
	local function LuaKeys(map)
		local out = {}
		for key, value in pairs(map) do
			if type(value) == "table" then
				for i = 1, 40 do
					if value[i] == Json.Null then
						value[i] = nil
					end
				end
			end
			out[tonumber(key) or key] = value
		end
		return out
	end

	local function AssertSection(want, got, where)
		AssertEq(#got.blocks, #want.blocks, where .. ": blocks")
		AssertEq(#got.first, #want.blocks, where .. ": first keys")
		for i = 1, #want.blocks do
			AssertEq(got.first[i], want.first[i], where .. ": first key " .. i)
			AssertEq(got.blocks[i], want.blocks[i], where .. ": block " .. i)
		end
	end

	Test("Compact rows: the price vectors give the same bytes and read back the same", function()
		AssertTrue(#vectors.prices > 20, "the vectors are read")
		for _, vector in ipairs(vectors.prices) do
			local raw, want = LuaKeys(vector.rows), vector.expected
			local rows, reason = PriceRows.Pack(raw, #vector.columns, NoStep)
			if want == nil or want == Json.Null then
				AssertEq(rows, nil, vector.name)
				AssertTrue(reason ~= nil, vector.name .. ": it says why")
			else
				assert(rows, vector.name .. ": it packs")
				AssertEq(rows.compact, vectors.format, vector.name .. ": format")
				AssertEq(rows.count, want.count, vector.name .. ": count")
				AssertEq(rows.columns, want.columns, vector.name .. ": columns")
				AssertSection(want.base, rows.base, vector.name .. ", base")
				AssertSection(want.variants, rows.variants, vector.name .. ", variants")
				AssertTrue(PriceRows.Check(rows, #vector.columns), vector.name .. ": it checks")
				AssertTrue(PriceRows.Same(raw, rows, #vector.columns, NoStep), vector.name .. ": it reads back the same")
			end
		end
	end)

	Test("Compact rows: the history vectors give the same bytes and read back the same", function()
		AssertTrue(#vectors.history > 8, "the vectors are read")
		for _, vector in ipairs(vectors.history) do
			local raw, want = LuaKeys(vector.items), vector.expected
			local rows = PriceRows.PackHistory(raw, NoStep)
			if want == nil or want == Json.Null then
				AssertEq(rows, nil, vector.name)
			else
				assert(rows, vector.name .. ": it packs")
				AssertEq(rows.count, want.count, vector.name .. ": count")
				for id, text in pairs(want.points) do
					AssertEq(rows.points[tonumber(id)], text, vector.name .. ": item " .. id)
				end
				AssertTrue(PriceRows.Check(rows), vector.name .. ": it checks")
				AssertTrue(PriceRows.Same(raw, rows, nil, NoStep), vector.name .. ": it reads back the same")
			end
		end
	end)

	Test("Compact rows: the manifest tells Agio Sync the format that the addon reads", function()
		local script = ReadFile("../scripts/write-manifest.ps1")
		AssertEq(tonumber(script:match("packed_format%s*=%s*(%d+)")), vectors.format, "packed_format")
		AssertEq(assert(PriceRows.Pack({ [1] = "1" }, 1, NoStep)).compact, vectors.format, "the format the addon writes")
	end)

	Test("Compact rows: the example files hold the vectors they come from", function()
		local ns = {}
		for _, name in ipairs({ "pricebook_active", "pricebook_houses", "pricebook_realm_1", "pricebook_history" }) do
			assert(loadfile("../tests/fixtures/compact/" .. name .. ".lua"))("Agio_Test", ns)
		end
		local byName = {}
		for _, vector in ipairs(vectors.prices) do
			byName[vector.name] = LuaKeys(vector.rows)
		end
		local own = ns.PricebookData.items
		AssertTrue(PriceRows.Check(own.data, #own.columns), "active: it checks")
		AssertTrue(PriceRows.Same(byName["items and variants, not in order"], own.data, #own.columns, NoStep), "active: the same rows")
		for _, book in ipairs({ ns.PricebookHouses, ns.PricebookRealms[1] }) do
			for key, house in pairs(book.houses) do
				AssertTrue(PriceRows.Check(house.data, #house.columns), key .. ": it checks")
				AssertTrue(PriceRows.Same(byName["one item"], house.data, #house.columns, NoStep), key .. ": the same rows")
			end
		end
		AssertTrue(PriceRows.Check(ns.PricebookHistory.items), "history: it checks")
		AssertTrue(PriceRows.Same(LuaKeys(vectors.history[1].items), ns.PricebookHistory.items, nil, NoStep), "history: the same points")
	end)

	-- A small generator of its own, so a failure can be repeated from its seed.
	local seed = 1
	local function Random(n)
		seed = (seed * 48271) % 2147483647
		return seed % n
	end

	local function RandomValue()
		local kind = Random(12)
		if kind == 0 then
			return ""
		elseif kind == 1 then
			return "0"
		elseif kind == 2 then
			return ("%d.%d"):format(Random(500), Random(100))
		elseif kind == 3 then
			return ("-%d"):format(Random(90000))
		elseif kind == 4 then
			return ("%d"):format(Random(2147483646) * 1000)
		end
		return ("%d"):format(Random(10 ^ (1 + Random(7))))
	end

	Test("Compact rows: 2,000 random tables answer the same in both forms", function()
		for t = 1, 2000 do
			seed = t
			local columns, raw, keys = 1 + Random(9), {}, {}
			for i = 1, Random(t % 50 == 0 and 400 or 40) do
				local fields = {}
				for c = 1, columns do
					fields[c] = RandomValue()
				end
				local id = 1 + Random(Random(2) == 0 and 60 or 250000)
				local suffix = Random(2) == 0 and Random(3000) - 100 or nil
				local key = suffix and (id .. ":" .. suffix) or id
				if Random(4) == 0 then
					for c = 1, columns do
						fields[c] = tonumber(fields[c])
					end
					raw[key] = fields
				else
					raw[key] = table.concat(fields, ",")
				end
				keys[i] = { id, suffix }
			end
			local rows = assert(PriceRows.Pack(raw, columns, NoStep), "table " .. t .. " packs")
			local where = "table " .. t
			AssertTrue(PriceRows.Check(rows, columns), where .. ": it checks")
			AssertTrue(PriceRows.Same(raw, rows, columns, NoStep), where .. ": the same rows")
			AssertEq(PriceRows.Count(rows), PriceRows.Count(raw), where .. ": count")
			AssertEq(PriceRows.HasAny(rows), PriceRows.HasAny(raw), where .. ": any")
			AssertEq(table.concat(PriceRows.ItemIds(rows), " "), table.concat(PriceRows.ItemIds(raw), " "), where .. ": ids")
			for c = 1, columns + 1 do
				AssertEq(PriceRows.Largest(rows, c), PriceRows.Largest(raw, c), where .. ": largest of column " .. c)
			end
			-- The keys that are there, and their neighbours, which mostly are not.
			for i = 1, #keys do
				for near = -1, 1 do
					local id, suffix = keys[i][1] + near, keys[i][2]
					local a, b = PriceRows.Get(raw, id, suffix, columns), PriceRows.Get(rows, id, suffix, columns)
					AssertEq(b == nil, a == nil, where .. ": a row")
					for c = 1, a and columns or 0 do
						AssertEq(b[c], a[c], where .. ": field " .. c)
					end
					for c = 1, columns + 1 do
						AssertEq(PriceRows.Field(rows, id, c), PriceRows.Field(raw, id, c), where .. ": the field alone " .. c)
					end
				end
			end
		end
		PriceRows.Clear()
		PackedRow.Clear()
	end)

	Test("Compact rows: 500 random histories answer the same in both forms", function()
		for t = 1, 500 do
			seed = t
			local raw = {}
			for id = 1, 1 + Random(20) do
				local parts = {}
				for part = 1, 2 do
					local key, points = 20000 * part, {}
					for i = 1, Random(40) do
						key = key + 1 + Random(4)
						points[i] = key .. "," .. (Random(9) == 0 and "" or Random(2000000)) .. ","
							.. (Random(9) == 0 and "0" or Random(2000000)) .. "," .. (Random(9) == 0 and "" or Random(300))
					end
					parts[part] = table.concat(points, ";")
				end
				raw[id] = Random(30) == 0 and "" or table.concat(parts, "|")
			end
			local rows = assert(PriceRows.PackHistory(raw, NoStep))
			AssertTrue(PriceRows.Check(rows), "history " .. t .. ": it checks")
			AssertTrue(PriceRows.Same(raw, rows, nil, NoStep), "history " .. t .. ": the same points")
			AssertEq(PriceRows.Points(rows, 999), nil, "an item without history")
		end
	end)

	Test("Compact rows: a different row, one more or one less is not the same table", function()
		local raw = { [10] = "5,6", [11] = "7,8", ["11:4"] = "9,9" }
		local rows = assert(PriceRows.Pack(raw, 2, NoStep))
		AssertTrue(PriceRows.Same(raw, rows, 2, NoStep), "the same")
		raw[11] = "7,9"
		AssertEq(PriceRows.Same(raw, rows, 2, NoStep), false, "another value")
		raw[11] = nil
		AssertEq(PriceRows.Same(raw, rows, 2, NoStep), false, "one less")
		raw[11], raw[12] = "7,8", "1,1"
		AssertEq(PriceRows.Same(raw, rows, 2, NoStep), false, "one more")
		AssertEq(PriceRows.Same(raw, rows, 3, NoStep), false, "other columns")
	end)

	Test("Compact rows: broken and unknown rows are refused, not read", function()
		local raw = {}
		for id = 1, 200 do
			raw[id] = id .. ",5,7"
			raw[id .. ":9"] = id .. ",,7"
		end
		local function Refused(change, reason, columns)
			local rows = assert(PriceRows.Pack(raw, 3, NoStep))
			AssertTrue(PriceRows.Check(rows, 3), "whole rows are accepted")
			change(rows)
			local ok, why = PriceRows.Check(rows, columns or 3)
			AssertEq(ok, false, "refused: " .. reason)
			AssertEq(why, reason, "the reason")
		end
		Refused(function(r) r.compact = 2 end, "form")
		Refused(function(r) r.compact = "1" end, "form")
		Refused(function(r) r.base.blocks[1] = r.base.blocks[1]:sub(1, -2) end, "broken")
		Refused(function(r) r.base.blocks[1] = "" end, "broken")
		Refused(function(r) r.base.blocks[1] = ("\255"):rep(40) end, "broken")
		Refused(function(r) r.variants.blocks[2] = nil end, "broken")
		Refused(function(r) r.variants = nil end, "broken")
		Refused(function(r) r.base.first[2] = "x" end, "broken")
		Refused(function(r) r.count = 5 end, "broken")
		Refused(function(r) r.base.blocks[1] = r.base.blocks[1]:sub(1, -2) .. " " end, "broken")
		Refused(function(r) r.base.blocks[1] = r.base.blocks[1]:sub(1, 5) .. "|" .. r.base.blocks[1]:sub(7) end, "broken")
		Refused(function(r) r.base.first[2] = r.base.first[1] end, "broken")
		Refused(function(r) r.base.first[2] = r.base.first[1] - 1 end, "broken")
		Refused(function(r) r.variants.first[2] = r.variants.first[1] end, "broken")
		Refused(function() end, "broken", 4)
		local ok = PriceRows.Check({ compact = 1, count = 2, points = { [1] = "!!" } })
		AssertEq(ok, false, "a history with an item missing")
		AssertEq(PriceRows.Check("text", 3), false, "not a table")
		AssertTrue(PriceRows.Check(raw, 3), "raw rows are read row by row")
	end)
end
