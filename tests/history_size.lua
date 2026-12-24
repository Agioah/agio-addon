-- Size budget of the price history (owner decision 2026-12-01): 1,500 relevant items, each with 168 hourly points (7 days)
-- and 90 daily points (the hourly point is the market price only; the daily point is the full record), serialized the way
-- the client writes a SavedVariables file, stay under 6 MB and far below the client's 65536-constant limit. The records are synthetic (deterministic), written through the codec the store uses.
-- Loaded by tests/run.lua: assert(loadfile("../tests/history_size.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local H = Agio.History365
	local Codec = Agio.HistoryCodec
	local SERIES = "us.normal.horde"

	local BUDGET_BYTES = 6 * 1024 * 1024
	local CONSTANT_LIMIT = 65536
	local ITEMS = 1500
	local HOURS = 7 * 24
	local DAYS = 90

	-- A deterministic pseudo-random generator (no os or math.random dependence): a linear congruential sequence.
	local function Rng(seed)
		local state = seed
		return function(n)
			state = (state * 1103515245 + 12345) % 2147483648
			return state % n
		end
	end

	-- Serializes a store table the way a SavedVariables file holds it, and counts its distinct constants (strings and numbers).
	local function Serialize(value, out, constants)
		local kind = type(value)
		if kind == "table" then
			out[#out + 1] = "{"
			for k, v in pairs(value) do
				out[#out + 1] = "["
				Serialize(k, out, constants)
				out[#out + 1] = "]="
				Serialize(v, out, constants)
				out[#out + 1] = ","
			end
			out[#out + 1] = "}"
		elseif kind == "string" then
			constants[value] = true
			out[#out + 1] = string.format("%q", value)
		elseif kind == "number" then
			constants[value] = true
			out[#out + 1] = tostring(value)
		elseif kind == "boolean" then
			out[#out + 1] = tostring(value)
		end
	end

	Test("Size budget: 1,500 relevant items with 168 hourly and 90 daily points stay under 6 MB and far below 65536 constants", function()
		local today, hour = H.TodayKey(), H.HourKey()
		local random = Rng(20261201)
		local store = {
			prices = { [SERIES] = {} },
			hourly = { [SERIES] = {} },
			demand = {},
			vendor = {},
			viewed = {},
			meta = { schema = Codec.SCHEMA },
		}
		for i = 1, ITEMS do
			local key = "i:" .. tostring(100000 + i * 37)
			-- Prices in copper, from about 2 silver to about 150 gold: the typical range of the market.
			local base = 200 + random(1500000)
			local daily, hourly = {}, {}
			for d = 0, DAYS - 1 do
				local mn = base + random(base / 10 + 1)
				daily[today - d] = Codec.Pack(mn, mn + random(base / 5 + 1), mn + random(base / 4 + 1), nil, nil)
			end
			for h = 0, HOURS - 1 do
				local mn = base + random(base / 10 + 1)
				-- The hourly point holds the market price only (owner decision 2026-12-01).
				hourly[hour - h] = Codec.PackMarket(mn + random(base / 5 + 1))
			end
			store.prices[SERIES][key] = Codec.Encode(daily)
			store.hourly[SERIES][key] = Codec.Encode(hourly)
			store.demand[key] = 4.5
			store.viewed[key] = today
		end

		local out, constants = {}, {}
		Serialize(store, out, constants)
		local text = table.concat(out)
		local distinct = 0
		for _ in pairs(constants) do
			distinct = distinct + 1
		end
		Agio.Log("info", "history", "size.budget", "History size at the budget", {
			bytes = #text, constants = distinct, items = ITEMS,
		})
		AssertTrue(#text < BUDGET_BYTES, "serialized size " .. tostring(#text) .. " bytes is over the 6 MB budget")
		AssertTrue(distinct < CONSTANT_LIMIT / 4, "distinct constants " .. tostring(distinct) .. " are not far below 65536")
		AssertEq(H.HourKey() - hour, 0, "the clock did not move during the test")
	end)
end
