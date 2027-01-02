-- Measures the saved copy and the compact form of the prices with invented data as large as a real install (57,600 rows per house,
-- 49,700 of them variants; 7,900 items and about 600,000 points of history). Offline figures: the client is not measured.
-- From addons/, one part at a time (each one stays under 1 GB and about a minute):
--   luajit -joff ../scripts/saved_copy_bench.lua <own|houses|history|reads|total>
-- Stock Lua 5.1 (the limit of constants is the one of the client's language version):
--   uv run --no-project --with lupa python ../scripts/saved_copy_bench.py <part>
-- `reads` runs on an older checkout too, so the same readers can be compared before and after.

local part = (arg and arg[1]) or BENCH_PART or "own"
local clock, format, concat, floor = os.clock, string.format, table.concat, math.floor
local fileOpen, chunk = io.open, loadfile

local Sandbox = assert(chunk("../scripts/wow_sandbox.lua"))()
Sandbox.InstallClock()
_G.CreateFrame = _G.CreateFrame or function()
	return setmetatable({}, { __index = function() return function() end end })
end
_G.debugprofilestop = function() return clock() * 1000 end

for _, path in ipairs({
	"Core/Strings", "Core/Init", "Core/Enums", "Core/Log", "Core/Json", "Core/Events", "Core/FrameJobs", "Core/Modules", "Core/ErrorReport",
	"Core/OpenTiming", "Core/LocalTime", "Core/Money", "Core/AHHouse", "Core/Client", "Core/ItemKey", "Core/ItemInfo", "Core/Contracts",
	"Core/GridColumns", "Core/PriceDownload", "Core/DataRetention", "Core/SniperSelection", "UI/Theme/TokensData", "UI/Theme/SkinFormat",
	"UI/Theme/Skins", "Core/ConfigSchema", "Core/Config", "Core/PackedRow", "Core/PriceRows", "Core/PriceDates", "Core/Pricebook",
	"Core/SavedPrices", "Core/HistoryStore", "Core/HistoryWanted", "Core/PriceLatest", "Core/HouseLatest", "Core/Imports",
	"Core/PriceEngine", "Adapters/AddonsAdapter", "Core/WebPrices", "Adapters/MarketProviderAdapter", "Core/Sync",
}) do
	local fh = fileOpen("Agio/" .. path .. ".lua", "r")
	if fh then
		fh:close()
		assert(chunk("Agio/" .. path .. ".lua"))("Agio", {})
	end
end
local Agio = _G.Agio
local Bridge = Agio.MarketProvider
Agio.Log = function() end
Bridge.GetActiveSeriesId = function() return "us.normal.horde" end
Bridge.GetActiveRegionRuleset = function() return "us.normal" end
local realGet = Agio.Config.Get
Agio.Config.Get = function(key, ...)
	return key == "priceDownload" and Agio.PriceDownload.Preset("full") or realGet(key, ...)
end

local seed = 7
local function Random(n)
	seed = (seed * 48271) % 2147483647
	return seed % n
end
local function Rnd()
	return Random(1000000) / 1000000
end

local COLUMNS = { "lowest", "typical", "longTerm", "salesPerDay", "listings", "asOfDay", "recent", "asOfHour" }
local ITEMS, VARIANTS = 7900, 49700
local ids, used = {}, {}
while #ids < ITEMS do
	local id = 25 + Random(250000)
	if not used[id] then
		used[id] = true
		ids[#ids + 1] = id
	end
end

local function Row(low)
	local typical = floor(low * (1 + Rnd() * 0.4))
	return format("%d,%d,%s,%s,%d,%d,%d,%d", low, typical, Random(12) == 0 and "" or tostring(floor(typical * (0.8 + Rnd() * 0.4))),
		tostring(floor(Rnd() ^ 4 * 500) / 10), 1 + Random(60), 20818 - (Random(10) == 0 and Random(30) or 0),
		floor(low * (0.95 + Rnd() * 0.2)), 499650 - (Random(5) == 0 and Random(700) or Random(4)))
end

-- The rows of one house as the text of a Lua table.
local function RowsText()
	local out, seen = { "{\n" }, {}
	for i = 1, ITEMS do
		out[#out + 1] = format('[%d]="%s",\n', ids[i], Row(floor(math.exp(Rnd() * 12 + 2))))
	end
	local n = 0
	while n < VARIANTS do
		local id = ids[1 + Random(1500)]
		local key = id .. ":" .. (1000 + Random(19000))
		if not seen[key] then
			seen[key] = true
			n = n + 1
			out[#out + 1] = format('["%s"]="%s",\n', key, Row(floor(5000 * math.exp(Rnd() * 2.5 + (id % 7) * 0.5))))
		end
	end
	out[#out + 1] = "}"
	return concat(out)
end

local COLUMNS_TEXT = '{"' .. concat(COLUMNS, '","') .. '"}'
local function ActiveText()
	return 'return {as_of_date="2026-12-10",no_value=0,series={region="us",ruleset="normal",faction="horde"},items={columns='
		.. COLUMNS_TEXT .. ",data=" .. RowsText() .. "}}"
end
local function HousesText(names)
	local out = {}
	for i = 1, #names do
		out[i] = names[i] .. '={as_of_date="2026-12-10",columns=' .. COLUMNS_TEXT .. ",data=" .. RowsText() .. "}"
	end
	return 'return {region="us",ruleset="normal",no_value=0,houses={' .. concat(out, ",") .. "}}"
end
local points = 0
local function HistoryText()
	local out = {}
	for i = 1, ITEMS do
		local low, lists = floor(math.exp(Rnd() * 12 + 2)), {}
		for l = 1, 2 do
			local list = {}
			for k = 1, l == 1 and Random(25) or 40 + Random(51) do
				low = math.max(1, floor(low * (0.93 + Rnd() * 0.14)))
				points = points + 1
				list[k] = (l == 1 and 499600 + k * 2 or 20720 + k) .. "," .. low .. "," .. (Random(33) == 0 and "" or floor(low * (1 + Rnd() * 0.3)))
					.. "," .. (Random(50) == 0 and "" or Random(60))
			end
			lists[l] = concat(list, ";")
		end
		out[i] = format('[%d]="%s",\n', ids[i], concat(lists, "|"))
	end
	return 'return {as_of_date="2026-12-10",all_items=true,series={region="us",ruleset="normal",faction="horde"},items={\n' .. concat(out) .. "}}"
end

local function MB()
	collectgarbage() collectgarbage()
	return collectgarbage("count") / 1024
end
local function Ms(fn)
	local started = clock()
	local a, b = fn()
	return (clock() - started) * 1000, a, b
end

-- The client's writer of saved data: one line per entry.
local function Serialize(v, out)
	if type(v) == "table" then
		out[#out + 1] = "{\n"
		for k, x in pairs(v) do
			out[#out + 1] = type(k) == "number" and "[" .. format("%.14g", k) .. "] = " or '["' .. k .. '"] = '
			Serialize(x, out)
			out[#out + 1] = ",\n"
		end
		out[#out + 1] = "}"
	elseif type(v) == "string" then
		out[#out + 1] = format("%q", v)
	elseif type(v) == "number" then
		out[#out + 1] = format("%.14g", v)
	else
		out[#out + 1] = tostring(v)
	end
end

-- Loads a file of Agio Sync and packs it in steps, as the client does. Returns the published table.
local queue = {}
local function RunFrames()
	while #queue > 0 do
		local due = queue
		queue = {}
		for i = 1, #due do
			due[i]()
		end
	end
end
local KIND = { active = "Agio_Prices", houses = "Agio_Houses", history = "Agio_History" }
Agio.AddonsAdapter.Load = function() return true end
local function Settle(kind, tbl)
	SavedStats = nil
	Agio.Log = function(_, _, event, _, data, ms)
		if event == "pack.done" then
			SavedStats = { ms = ms, frames = data.frames, longest = data.longestMs }
		elseif event == "pack.refused" or event == "job.failed" or event == "settle" then
			error(event .. " " .. tostring(data and (data.reason or data.error or data.stack)))
		end
	end
	_G.C_Timer = { After = function(_, fn) queue[#queue + 1] = fn end }
	local ns = { T = tbl }
	tbl = nil
	Agio.SavedPrices.Offer(KIND[kind], ns, { [kind] = "T" })
	local settleMs = Ms(function() Agio.SavedPrices.Settle(KIND[kind]) end)
	RunFrames()
	_G.C_Timer = nil
	return settleMs
end

local function Constants(tbl, seen, n)
	for k, v in pairs(tbl) do
		if not seen[k] then seen[k] = true n = n + 1 end
		if type(v) == "table" then
			n = Constants(v, seen, n)
		elseif not seen[v] then
			seen[v] = true
			n = n + 1
		end
	end
	return n
end

local GLOBAL = { active = "AgioPricesCopy", houses = "AgioHousesCopy", history = "AgioHistoryCopy" }
local function File(name, kind, text)
	local size = #text / 1048576
	local before = MB()
	local loadMs, tbl = Ms(function() return assert(loadstring(text))() end)
	local peak = collectgarbage("count") / 1024 - before
	print(format("%s: file of Agio Sync %.1f MB, load %.0f ms, constants %d, memory %.1f MB (%.1f before a collection)",
		name, size, loadMs, Constants(tbl, {}, 0), MB() - before, peak))
	if not Agio.SavedPrices then
		return
	end
	collectgarbage("restart")
	local settleMs = Settle(kind, tbl)
	peak = collectgarbage("count") / 1024 - before
	tbl = nil
	local first = SavedStats
	print(format("  packing: settle %.1f ms, %.0f ms in %d frames, longest frame %.1f ms; memory %.2f MB (%.1f before a collection)",
		settleMs, first.ms, first.frames, first.longest, MB() - before, peak))
	-- The logout, and the login after an update: the copy alone.
	local out = {}
	local writeMs = Ms(function() out[1] = GLOBAL[kind] .. " = " Serialize(_G[GLOBAL[kind]], out) end)
	local saved = concat(out)
	out = nil
	print(format("  saved file %.2f MB, constants %d, write %.0f ms (in Lua)", #saved / 1048576, Constants(_G[GLOBAL[kind]], {}, 0), writeMs))
	Agio.Pricebook.ResetForTests()
	Bridge.ResetForTests()
	_G[GLOBAL[kind]] = nil
	before = MB()
	local savedMs = Ms(function() assert(loadstring(saved))() end)
	local again = Settle(kind, nil)
	print(format("  after an update: load %.0f ms, settle %.1f ms, memory %.2f MB, origin %s", savedMs, again, MB() - before, tostring(Agio.Pricebook.Origin(kind))))
	-- The same file again on the same day: compared, not packed.
	settleMs = Settle(kind, assert(loadstring(text))())
	print(format("  the same file again: settle %.1f ms, %.0f ms in %d frames, longest frame %.1f ms", settleMs, SavedStats.ms, SavedStats.frames, SavedStats.longest))
end

if part == "own" then
	File("own house", "active", ActiveText())
elseif part == "houses" then
	File("two houses", "houses", HousesText({ "alliance", "neutral" }))
elseif part == "history" then
	local text = HistoryText()
	print(points .. " points")
	File("history", "history", text)
elseif part == "total" then
	local before = MB()
	Settle("active", assert(loadstring(ActiveText()))())
	Settle("houses", assert(loadstring(HousesText({ "alliance", "neutral" })))())
	Settle("history", assert(loadstring(HistoryText()))())
	print(format("everything loaded and packed: %.1f MB", MB() - before))
elseif part == "reads" then
	local parts = {
		active = assert(loadstring(ActiveText()))(), houses = assert(loadstring(HousesText({ "alliance", "neutral" })))(),
		history = assert(loadstring(HistoryText()))(),
	}
	local pick = {}
	for i = 1, 20000 do
		pick[i] = "i:" .. ids[1 + Random(ITEMS)]
	end
	if Agio.SavedPrices then
		for _, kind in ipairs({ "active", "houses", "history" }) do
			Settle(kind, parts[kind])
		end
	else
		for _, kind in ipairs({ "active", "houses", "history" }) do
			Agio.Pricebook.Set(kind, parts[kind])
		end
	end
	parts = nil
	Agio.Log = function() end
	MB()
	local PE = Agio.PriceEngine
	local web = (os.getenv("BENCH_WEB") or "") ~= ""
	if web then
		Agio.WebPrices.ApplyScope("us", "normal")
		assert(Agio.WebPrices.Add({ schema = "agio.web_prices", schema_version = 1, region = "us", ruleset = "normal", faction = "horde",
			as_of_hour = 1, columns = COLUMNS, items = { [1] = "1,1,1,1,1,1,1,1" } }))
	end
	-- The best of seven samples, in ms. The clock counts whole milliseconds, so a sample repeats the work for 60 ms or more.
	local function Best(name, fn, setup)
		local best = math.huge
		for _ = 1, 7 do
			collectgarbage()
			local started, runs, spent = clock(), 0, 0
			repeat
				if setup then setup() end
				fn()
				runs, spent = runs + 1, (clock() - started) * 1000
			until spent >= 60
			best = math.min(best, spent / runs)
			if spent > 300 then break end
		end
		print(format("%-58s %8.2f ms", name, best))
	end
	local function Clear()
		Agio.PackedRow.Clear()
		if Agio.PriceRows then Agio.PriceRows.Clear() end
	end
	Best("tooltips: 20,000 random items, GetItemPrices", function() for i = 1, #pick do Bridge.GetItemPrices(pick[i]) end end, Clear)
	Best("a list drawn again: 40 items, 500 times", function() for _ = 1, 500 do for i = 1, 40 do Bridge.GetItemPrices(pick[i]) end end end)
	Best("lists: 7,900 items, GetListPrices", function() for i = 1, ITEMS do PE.GetListPrices("i:" .. ids[i]) end end, Clear)
	Best("Browse: 7,900 items, GetPrice", function() for i = 1, ITEMS do PE.GetPrice("i:" .. ids[i]) end end, Clear)
	Best("Full Scan: item keys, first build", function() Bridge.GetAllItemKeys() end, function() Agio.Events.Emit("PRICEBOOK_PUBLISHED", { kind = "x" }) end)
	Best("Full Scan: GetItemPrices of every key", function() for _, key in ipairs(Bridge.GetAllItemKeys()) do Bridge.GetItemPrices(key) end end, Clear)
	Best("Top sellers: units sold of a whole house", function() for _, id in ipairs(Bridge.GetHouseItemIds("neutral")) do Bridge.GetHouseSalesPerDay("neutral", id) end end)
	Best("Top sellers: the ranking of the own house", function() PE.WarmTopSellers() end, function() Clear() Agio.Events.Emit("PRICEBOOK_PUBLISHED", { kind = "x" }) end)
	Best("Deals: 7,900 items in two houses", function() for i = 1, ITEMS do PE.GetHouseStats("i:" .. ids[i], "neutral") PE.GetHouseStats("i:" .. ids[i], "horde") end end, Clear)
	Best("charts: history of 2,000 items", function() for i = 1, 2000 do Bridge.GetHistoryPoints(pick[i], true) end end)
	local dates = Ms(function() Bridge.GetHouseAsOfHour("horde") Bridge.GetHouseAsOfHour("neutral") end)
	print(format("%-58s %8.1f ms", "newest hour of two houses, once", dates))
end
