-- Dev-only QA helper (#231): compares the last Full Scan reading with a follow-up normal search
-- across 10 stackable items so the owner can check whether the replicate list misses auctions.
-- Never corrects any price and is never loaded in release builds (Agio_QA only).
local Agio = _G.Agio or {}
_G.Agio = Agio

local QA = Agio.QA or {}
Agio.QA = QA

local DEFAULT_ITEMS = {
	{ id = 2589, name = "Linen Cloth" },
	{ id = 2592, name = "Wool Cloth" },
	{ id = 4306, name = "Silk Cloth" },
	{ id = 4338, name = "Mageweave Cloth" },
	{ id = 14047, name = "Runecloth" },
	{ id = 2770, name = "Copper Ore" },
	{ id = 2772, name = "Iron Ore" },
	{ id = 10620, name = "Thorium Ore" },
	{ id = 13464, name = "Golden Sansam" },
	{ id = 16204, name = "Illusion Dust" },
}

local watchedById = {}
for i = 1, #DEFAULT_ITEMS do
	watchedById[DEFAULT_ITEMS[i].id] = DEFAULT_ITEMS[i].name
end

local lastFullScan = {} -- itemID -> { min, totalQty, listings }

local function RecordFullScanRow(itemID, row)
	if not watchedById[itemID] or type(row) ~= "table" then
		return
	end
	lastFullScan[itemID] = {
		min = tonumber(row.min),
		totalQty = tonumber(row.totalQty),
		listings = tonumber(row.listings),
	}
end

--- Starts capturing the 10 stackable items during the next Full Scan (dev-only hook, zero cost when idle).
function QA.StartStackableCapture()
	lastFullScan = {}
	if Agio.AuctionScanner and type(Agio.AuctionScanner.SetDebugRowHook) == "function" then
		Agio.AuctionScanner.SetDebugRowHook(RecordFullScanRow)
		return true
	end
	return false
end

--- Stops the dev row hook.
function QA.StopStackableCapture()
	if Agio.AuctionScanner and type(Agio.AuctionScanner.SetDebugRowHook) == "function" then
		Agio.AuctionScanner.SetDebugRowHook(nil)
	end
end

local function FmtNum(v)
	return v ~= nil and tostring(v) or "-"
end

local function FmtDiff(a, b)
	if a == nil or b == nil then
		return "-"
	end
	local d = b - a
	return (d > 0 and "+" or "") .. tostring(d)
end

--- Compares Full Scan vs follow-up search rows for the 10 stackable items.
--- `searchRows`: map itemID -> { min, totalQty, listings } (required in offline tests; in-game caller passes live results).
--- `fullRows`: optional override map itemID -> { min, totalQty, listings } (defaults to captured Full Scan rows).
---@param searchRows table<number, table>|nil
---@param fullRows table<number, table>|nil
---@return table[] rows, string report
function QA.CompareStackable(searchRows, fullRows)
	local full = type(fullRows) == "table" and fullRows or lastFullScan
	local search = type(searchRows) == "table" and searchRows or {}
	local out = {}
	local lines = {
		"ID    | Item              | FullMin | SrchMin | DiffMin | FullQty | SrchQty | DiffQty | FullLots | SrchLots",
		"------+-------------------+---------+---------+---------+---------+---------+---------+----------+---------",
	}
	for i = 1, #DEFAULT_ITEMS do
		local item = DEFAULT_ITEMS[i]
		local f = full[item.id] or {}
		local s = search[item.id] or {}
		local row = {
			itemID = item.id,
			name = item.name,
			fullMin = tonumber(f.min),
			searchMin = tonumber(s.min),
			diffMin = (tonumber(f.min) and tonumber(s.min)) and (tonumber(s.min) - tonumber(f.min)) or nil,
			fullQty = tonumber(f.totalQty),
			searchQty = tonumber(s.totalQty),
			diffQty = (tonumber(f.totalQty) and tonumber(s.totalQty)) and (tonumber(s.totalQty) - tonumber(f.totalQty)) or nil,
			fullListings = tonumber(f.listings),
			searchListings = tonumber(s.listings),
		}
		out[#out + 1] = row
		lines[#lines + 1] = string.format(
			"%-5d | %-17s | %7s | %7s | %7s | %7s | %7s | %7s | %8s | %8s",
			row.itemID,
			row.name,
			FmtNum(row.fullMin),
			FmtNum(row.searchMin),
			FmtDiff(row.fullMin, row.searchMin),
			FmtNum(row.fullQty),
			FmtNum(row.searchQty),
			FmtDiff(row.fullQty, row.searchQty),
			FmtNum(row.fullListings),
			FmtNum(row.searchListings)
		)
	end
	local report = table.concat(lines, "\n")
	if Agio.Log then
		Agio.Log("info", "qa", "stackable.compare", "Compared Full Scan against follow-up searches", {
			items = #out,
		})
	end
	return out, report
end

--- Single entry point for dev tools (including a future /ag qa command).
---@param searchRows table<number, table>|nil
---@param fullRows table<number, table>|nil
---@return table[] rows, string report
function QA.RunStackableCheck(searchRows, fullRows)
	local rows, report = QA.CompareStackable(searchRows, fullRows)
	if Agio.Print then
		Agio.Print(report)
	end
	return rows, report
end

QA.STACKABLE_ITEMS = DEFAULT_ITEMS
