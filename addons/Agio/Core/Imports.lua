local Agio = _G.Agio or {}
_G.Agio = Agio

-- Registry and detection of optional third-party auction price readers (Agio_Import).
-- Keeps no data of other addons: only the supported list, detection, session state and safe dispatch.

local Imports = {}
Agio.Imports = Imports

local FUTURE_TOLERANCE_SEC = 86400
local IMPORT_ADDON = "Agio_Import"

-- Priority order: on a tie in timestamp, the earlier entry wins.
Imports.SUPPORTED = {
	{ key = "ahdb", folder = "AuctionDB", name = "AHDB" },
	{ key = "auctionator", folder = "Auctionator", name = "Auctionator" },
	{ key = "tradeskillmaster", folder = "TradeSkillMaster", name = "TradeSkillMaster" },
}

local BY_KEY = {}
for i = 1, #Imports.SUPPORTED do
	local entry = Imports.SUPPORTED[i]
	BY_KEY[entry.key] = entry
end

local started = false
local detected = nil -- map key -> true once Detect/Start ran, or nil
local readers = {}   -- map key -> reader table
local disabled = {}  -- map key -> true after an error or format failure

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	if type(_G.GetServerTime) == "function" then
		return _G.GetServerTime()
	end
	return 0
end

local function DisableReader(entry, reason, detail)
	if disabled[entry.key] then
		return
	end
	disabled[entry.key] = true
	if Agio.Log then
		Agio.Log("warn", "imports", "reader.disabled", "Import reader disabled for this session", {
			source = entry.key,
			label = entry.name,
			reason = reason,
			detail = detail and tostring(detail) or nil,
		})
	end
end

local function CallReader(entry, methodName, houseKey, itemKey)
	local reader = readers[entry.key]
	if not reader or disabled[entry.key] then
		return nil
	end
	local fn = reader[methodName]
	if type(fn) ~= "function" then
		return nil
	end
	local ok, result, errTag = Agio.SafeCall("imports", "read." .. entry.key, fn, houseKey, itemKey)
	if not ok then
		DisableReader(entry, "error", result)
		return nil
	end
	if result == nil and errTag == "format" then
		DisableReader(entry, "format")
		return nil
	end
	return type(result) == "table" and result or nil
end

local function BuildDetected()
	local adapter = Agio.AddonsAdapter
	local found = {}
	if not adapter or type(adapter.IsInstalled) ~= "function" or type(adapter.IsEnabled) ~= "function" then
		return found
	end
	for i = 1, #Imports.SUPPORTED do
		local entry = Imports.SUPPORTED[i]
		if adapter.IsInstalled(entry.folder) and adapter.IsEnabled(entry.folder) then
			found[#found + 1] = entry
		end
	end
	return found
end

--- Detects supported auction addons that are installed and enabled, in priority order.
---@return { key: string, folder: string, name: string }[]
function Imports.Detect()
	local found = BuildDetected()
	detected = {}
	for i = 1, #found do
		detected[found[i].key] = true
	end
	return found
end

--- Starts import detection once per session and loads Agio_Import if at least one supported addon is active.
function Imports.Start()
	if started then
		return
	end
	started = true
	local found = Imports.Detect()
	if #found == 0 then
		if Agio.Log then
			Agio.Log("debug", "imports", "detect.none", "No supported auction addon detected; Agio_Import not loaded")
		end
		return
	end
	local adapter = Agio.AddonsAdapter
	if adapter and type(adapter.IsInstalled) == "function" and type(adapter.IsEnabled) == "function"
		and type(adapter.Load) == "function"
		and adapter.IsInstalled(IMPORT_ADDON) and adapter.IsEnabled(IMPORT_ADDON) then
		adapter.Load(IMPORT_ADDON)
	end
end

--- True when the given supported key was detected as installed and enabled.
---@param key string
---@return boolean
function Imports.IsDetected(key)
	if type(key) ~= "string" or not BY_KEY[key] then
		return false
	end
	if detected == nil then
		Imports.Detect()
	end
	return detected ~= nil and detected[key] == true
end

--- Registers a reader for a detected supported addon key. Refuses unknown or undetected keys.
---@param key string
---@param reader table
---@return boolean
function Imports.Register(key, reader)
	if type(key) ~= "string" or not BY_KEY[key] or type(reader) ~= "table" then
		return false
	end
	if not Imports.IsDetected(key) then
		return false
	end
	readers[key] = reader
	return true
end

--- True when at least one reader is registered and not disabled for this session.
---@return boolean
function Imports.IsActive()
	for i = 1, #Imports.SUPPORTED do
		local key = Imports.SUPPORTED[i].key
		if readers[key] and not disabled[key] then
			return true
		end
	end
	return false
end

--- Display names of the active readers in priority order.
---@return string[]
function Imports.Sources()
	local out = {}
	for i = 1, #Imports.SUPPORTED do
		local entry = Imports.SUPPORTED[i]
		if readers[entry.key] and not disabled[entry.key] then
			out[#out + 1] = entry.name
		end
	end
	return out
end

-- A positive number, else nil.
---@param v any
---@return number|nil
local function Positive(v)
	return type(v) == "number" and v > 0 and v or nil
end

--- The imported price of an item in a house, or nil. The lowest and the median are chosen apart, each from the addon with the
--- newest UTC day (an addon may only know the day, so on the same day the priority order decides). An addon with no median
--- never hides the median of another one. Dates more than 1 day in the future are ignored.
---@param houseKey string
---@param itemKey string
---@return table|nil { lowest, lowestAt, lowestFrom, quantity, houseUncertain, median, medianAt, medianFrom }
function Imports.Get(houseKey, itemKey)
	if not Imports.IsActive() or type(houseKey) ~= "string" or type(itemKey) ~= "string" then
		return nil
	end
	local maxAt = NowSec() + FUTURE_TOLERANCE_SEC
	local out = {}
	for i = 1, #Imports.SUPPORTED do
		local entry = Imports.SUPPORTED[i]
		local row = CallReader(entry, "Read", houseKey, itemKey)
		local at = row and Positive(row.at) or nil
		if row and at and at <= maxAt then
			local day = math.floor(at / 86400)
			local lowest, median = Positive(row.lowest), Positive(row.median)
			local recent, longTerm, listings = Positive(row.recent), Positive(row.longTerm), Positive(row.listings)
			if lowest and (not out.lowestAt or day > math.floor(out.lowestAt / 86400)) then
				out.lowest, out.lowestAt, out.lowestFrom = lowest, at, entry.name
				out.quantity = Positive(row.quantity)
				out.houseUncertain = row.houseUncertain == true or nil
			end
			if median and (not out.medianAt or day > math.floor(out.medianAt / 86400)) then
				out.median, out.medianAt, out.medianFrom = median, at, entry.name
			end
			if recent and not out.recent then
				out.recent, out.recentFrom = recent, entry.name
			end
			if longTerm and not out.longTerm then
				out.longTerm, out.longTermFrom = longTerm, entry.name
			end
			if listings and not out.listings then
				out.listings, out.listingsFrom = listings, entry.name
			end
		end
	end
	return (out.lowest or out.median or out.recent or out.longTerm or out.listings) and out or nil
end

--- Points of the first active reader (priority order) that has hourly or daily points for this house and item key.
---@param houseKey string
---@param itemKey string
---@return table|nil { hourly, daily, importedFrom }
function Imports.GetPoints(houseKey, itemKey)
	if not Imports.IsActive() or type(houseKey) ~= "string" or type(itemKey) ~= "string" then
		return nil
	end
	for i = 1, #Imports.SUPPORTED do
		local entry = Imports.SUPPORTED[i]
		if readers[entry.key] and not disabled[entry.key] then
			local pts = CallReader(entry, "ReadPoints", houseKey, itemKey)
			if type(pts) == "table" then
				local hourly = type(pts.hourly) == "table" and pts.hourly or {}
				local daily = type(pts.daily) == "table" and pts.daily or {}
				if #hourly > 0 or #daily > 0 then
					return {
						hourly = hourly,
						daily = daily,
						importedFrom = entry.name,
					}
				end
			end
		end
	end
	return nil
end

--- True when a detected reader is registered, not disabled, and reports having usable data.
---@param key string
---@return boolean
function Imports.HasData(key)
	local entry = type(key) == "string" and BY_KEY[key] or nil
	if not entry or disabled[key] then
		return false
	end
	local reader = readers[key]
	if not reader then
		return false
	end
	if type(reader.HasData) ~= "function" then
		return true
	end
	local ok, result = Agio.SafeCall("imports", "hasData." .. key, reader.HasData)
	if not ok then
		DisableReader(entry, "error", result)
		return false
	end
	return result == true
end

--- Region-only market data (average sale price, sale rate, sold per day) from the first active reader that provides it.
--- Never used as the price of a house.
---@param itemKey string
---@return table|nil { regionSaleAvg, regionSaleRate, regionSoldPerDay, region, from }
function Imports.GetRegion(itemKey)
	if not Imports.IsActive() or type(itemKey) ~= "string" then
		return nil
	end
	for i = 1, #Imports.SUPPORTED do
		local entry = Imports.SUPPORTED[i]
		local reader = readers[entry.key]
		if reader and not disabled[entry.key] and type(reader.ReadRegion) == "function" then
			local ok, result, errTag = Agio.SafeCall("imports", "readRegion." .. entry.key, reader.ReadRegion, itemKey)
			if not ok then
				DisableReader(entry, "error", result)
			elseif result == nil and errTag == "format" then
				DisableReader(entry, "format")
			elseif type(result) == "table" then
				result.from = entry.name
				return result
			end
		end
	end
	return nil
end

--- Test seam: clears session state, detection cache, registered readers and disabled flags.
function Imports.ResetForTests()
	started = false
	detected = nil
	readers = {}
	disabled = {}
end

if Agio.OnReady then
	Agio.OnReady(function()
		Imports.Start()
	end)
end

return Imports
