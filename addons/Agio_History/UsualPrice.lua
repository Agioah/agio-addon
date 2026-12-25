local Agio = _G.Agio or {}
_G.Agio = Agio

-- The usual price of an item in each auction house: the player's own estimate of its normal price, the median of the lowest
-- unit buyout of its last days with a COMPLETE Full Scan of that house. Only a complete Full Scan writes it (Data/AuctionScanner.lua,
-- RecordScanRow, in the scan's own chunks); browses, searches, item reads and the Sniper never do. It lives in this load-on-demand
-- addon, in its own saved global (not in the history series AgioHistoryStore), so it loads with the Auction House and not at login:
--   AgioHistoryUsual.usualLow["<region>.<ruleset>.<house>"][itemKey] = "<day>:<copper>,<day>:<copper>,..."   days ascending, at most 14
--   AgioHistoryUsual.usualLowDays["<region>.<ruleset>.<house>"]     = "<day>,<day>,..."                       days with a complete scan, at most 14
-- While this addon is not loaded, Agio.UsualPrice does not exist and PriceEngine returns nil / 0.
-- The saved global is bound at ADDON_LOADED of this addon, like the history store (History365.lua): before it nothing is
-- read or created, and every read goes to the global, never to a cached table.
-- Whole numbers are base-36 text (as Core/PriceLatest.lua). A day is the UTC day key (floor(unix / 86400)). The item key is the
-- plain "i:<id>" the scan keys its rows with. A later complete scan of the same day replaces that day's copper.
-- Only the last 14 days count when read (today minus 13 to today); an older entry is ignored and dropped by the first prune
-- of its bucket in a session.

local UsualPrice = {}
Agio.UsualPrice = UsualPrice

local WINDOW_DAYS = 14
-- The saved global of this addon (SavedVariables in Agio_History.toc). Its tables are created when missing.
local STORE_NAME = "AgioHistoryUsual"
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local HOUSE_KEYS = { horde = true, alliance = true, neutral = true }
local SECONDS_PER_DAY = 86400
-- Buckets already pruned in this session, by bucket name.
local pruned = {}
-- Whether the saved global is bound (ADDON_LOADED of this addon, see the listener at the end of this file).
local bound = false
local warnedUnbound = false

local function NowSec()
	if type(_G.time) == "function" then
		return _G.time()
	end
	if type(_G.GetServerTime) == "function" then
		return _G.GetServerTime()
	end
	return 0
end

-- Milliseconds on the client clock, for the duration of a prune (0 when the client has no clock).
---@return number
local function ClockMs()
	if type(_G.GetTime) == "function" then
		return _G.GetTime() * 1000
	end
	return 0
end

-- The UTC day key of a time (the history clock: UTC days), or of now.
---@param atSec number|nil
---@return integer
local function DayOf(atSec)
	if Agio.HistoryStore and Agio.HistoryStore.TodayKey then
		return Agio.HistoryStore.TodayKey(atSec)
	end
	return math.floor((atSec or NowSec()) / SECONDS_PER_DAY)
end

--- Base-36 text of a non-negative whole number.
---@param n number
---@return string
local function ToBase36(n)
	n = math.floor(n)
	if n <= 0 then
		return "0"
	end
	local out = {}
	while n > 0 do
		local d = n % 36
		out[#out + 1] = string.sub(DIGITS, d + 1, d + 1)
		n = math.floor(n / 36)
	end
	return string.reverse(table.concat(out))
end

--- Reads the entries of an item ("<day>:<copper>,..."), ascending by day. A malformed piece is skipped.
---@param text any
---@return { day: integer, copper: integer }[]
local function ParseEntries(text)
	local out = {}
	if type(text) ~= "string" then
		return out
	end
	for piece in string.gmatch(text, "[^,]+") do
		local d, c = string.match(piece, "^(%w+):(%w+)$")
		local day, copper = d and tonumber(d, 36) or nil, c and tonumber(c, 36) or nil
		if day and copper then
			out[#out + 1] = { day = day, copper = copper }
		end
	end
	return out
end

---@param list { day: integer, copper: integer }[]  ascending by day
---@return string
local function PackEntries(list)
	local parts = {}
	for i = 1, #list do
		parts[i] = ToBase36(list[i].day) .. ":" .. ToBase36(list[i].copper)
	end
	return table.concat(parts, ",")
end

--- Reads the days of a house's scan list ("<day>,<day>,..."), ascending.
---@param text any
---@return integer[]
local function ParseDays(text)
	local out = {}
	if type(text) ~= "string" then
		return out
	end
	for piece in string.gmatch(text, "[^,]+") do
		local day = tonumber(piece, 36)
		if day then
			out[#out + 1] = day
		end
	end
	return out
end

---@param days integer[]  ascending
---@return string
local function PackDays(days)
	local parts = {}
	for i = 1, #days do
		parts[i] = ToBase36(days[i])
	end
	return table.concat(parts, ",")
end

-- The day key of the first day of the window that ends today: the oldest day that still counts.
---@param today integer
---@return integer
local function WindowStart(today)
	return today - (WINDOW_DAYS - 1)
end

-- The item key the usual price is stored under ("i:<id>"), nil when the input names no item.
---@param itemKey any
---@return string|nil
local function PlainKey(itemKey)
	local id = Agio.ItemKey and Agio.ItemKey.ToID(itemKey) or nil
	if not id or id <= 0 then
		return nil
	end
	return "i:" .. tostring(math.floor(id))
end

-- Drops, from one bucket, the items whose newest day is older than the window. Runs once per bucket and session, at its
-- first access, and logs one info line with the count removed, kept and the duration.
---@param name string
---@param bucket table
local function Prune(name, bucket)
	if pruned[name] then
		return
	end
	pruned[name] = true
	local startMs = ClockMs()
	local from = WindowStart(DayOf())
	local removed, kept = 0, 0
	for key, text in pairs(bucket) do
		local entries = ParseEntries(text)
		local newest = entries[#entries]
		if newest == nil or newest.day < from then
			bucket[key] = nil
			removed = removed + 1
		else
			kept = kept + 1
		end
	end
	Agio.Log("info", "house", "usual.pruned", "Usual prices older than 14 days removed", {
		bucket = name,
		removed = removed,
		kept = kept,
	}, math.max(0, ClockMs() - startMs))
end

-- The saved global of this addon, with its two tables (created when missing, after the bind). nil before the bind: nothing
-- is read or created then, and a read answers nothing (one warning per session).
---@return table|nil
local function Store()
	if not bound then
		if not warnedUnbound then
			warnedUnbound = true
			Agio.Log("warn", "house", "usual.unbound", "The saved usual prices are not loaded yet: reads are empty and writes are not kept until ADDON_LOADED", {})
		end
		return nil
	end
	local db = _G[STORE_NAME]
	if type(db) ~= "table" then
		db = {}
		_G[STORE_NAME] = db
	end
	if type(db.usualLow) ~= "table" then db.usualLow = {} end
	if type(db.usualLowDays) ~= "table" then db.usualLowDays = {} end
	return db
end

-- The saved bucket of one house in the active scope. nil while the scope is unresolved or the store is not bound; created
-- on a write only.
---@param houseKey string
---@param create boolean
---@return table|nil
local function Bucket(houseKey, create)
	if not HOUSE_KEYS[houseKey] or not Agio.HouseLatest then
		return nil
	end
	local name = Agio.HouseLatest.BucketName(houseKey)
	if not name then
		return nil
	end
	local db = Store()
	if not db then
		return nil
	end
	local bucket = db.usualLow[name]
	if type(bucket) ~= "table" and create then
		bucket = {}
		db.usualLow[name] = bucket
	end
	if type(bucket) ~= "table" then
		return nil
	end
	Prune(name, bucket)
	return bucket
end

-- The packed scan-day list of one house in the active scope (see the header), and the bucket name it belongs to.
---@param houseKey string
---@return string|nil text
---@return string|nil name
local function DaysOf(houseKey)
	if not HOUSE_KEYS[houseKey] or not Agio.HouseLatest then
		return nil, nil
	end
	local name = Agio.HouseLatest.BucketName(houseKey)
	local db = name and Store() or nil
	if not db then
		return nil, nil
	end
	return db.usualLowDays[name], name
end

--- Stores the lowest unit buyout of an item that a complete Full Scan of a house read at atSec. The day is the UTC day of
--- atSec; an entry of the same day is replaced, and only the 14 most recent days are kept. Returns false when nothing was
--- stored (unknown house, an item that is not "i:<id>", a non-positive price, or no scope).
---@param houseKey string  "horde" | "alliance" | "neutral"
---@param itemKey any
---@param copper number
---@param atSec number|nil  unix seconds of the scan's reading (now when nil)
---@return boolean stored
function UsualPrice.RecordFor(houseKey, itemKey, copper, atSec)
	local key = PlainKey(itemKey)
	local price = math.floor(tonumber(copper) or 0)
	if not key or price <= 0 then
		return false
	end
	local bucket = Bucket(houseKey, true)
	if not bucket then
		return false
	end
	local day = DayOf(tonumber(atSec) or NowSec())
	local list = ParseEntries(bucket[key])
	local found = false
	for i = 1, #list do
		if list[i].day == day then
			list[i].copper = price
			found = true
			break
		end
	end
	if not found then
		list[#list + 1] = { day = day, copper = price }
		table.sort(list, function(a, b) return a.day < b.day end)
	end
	while #list > WINDOW_DAYS do
		table.remove(list, 1)
	end
	bucket[key] = PackEntries(list)
	return true
end

--- Records that a complete Full Scan of a house ran on the UTC day of atSec: the scan day is listed (at most 14 days).
--- Returns false when nothing was stored (unknown house, or no saved data or scope).
---@param houseKey string
---@param atSec number|nil
---@return boolean stored
function UsualPrice.MarkScanDay(houseKey, atSec)
	local text, name = DaysOf(houseKey)
	if not name then
		return false
	end
	local days = ParseDays(text)
	local day = DayOf(tonumber(atSec) or NowSec())
	local present = false
	for i = 1, #days do
		if days[i] == day then
			present = true
			break
		end
	end
	if not present then
		days[#days + 1] = day
		table.sort(days)
	end
	while #days > WINDOW_DAYS do
		table.remove(days, 1)
	end
	local db = Store()
	if not db then
		return false
	end
	db.usualLowDays[name] = PackDays(days)
	return true
end

--- How many of the last 14 days (today minus 13 to today) had a complete Full Scan of a house: 0 to 14.
---@param houseKey string
---@return integer
function UsualPrice.ScanDays(houseKey)
	local text = DaysOf(houseKey)
	local today = DayOf()
	local from = WindowStart(today)
	local count = 0
	local days = ParseDays(text)
	for i = 1, #days do
		if days[i] >= from and days[i] <= today then
			count = count + 1
		end
	end
	return count
end

--- The usual price of an item in a house: the median of the lowest unit buyouts of the days of the last 14 (the mean of the
--- two middle values when their count is even, floored). Returns copper and the number of days it is the median of, or nil
--- and 0 when the item has no day in the window.
---@param houseKey string
---@param itemKey any
---@return number|nil copper
---@return integer days
function UsualPrice.Get(houseKey, itemKey)
	local key = PlainKey(itemKey)
	local bucket = key and Bucket(houseKey, false) or nil
	if type(bucket) ~= "table" then
		return nil, 0
	end
	local today = DayOf()
	local from = WindowStart(today)
	local values = {}
	local entries = ParseEntries(bucket[key])
	for i = 1, #entries do
		if entries[i].day >= from and entries[i].day <= today then
			values[#values + 1] = entries[i].copper
		end
	end
	local n = #values
	if n == 0 then
		return nil, 0
	end
	table.sort(values)
	if n % 2 == 1 then
		return values[(n + 1) / 2], n
	end
	return math.floor((values[n / 2] + values[n / 2 + 1]) / 2), n
end

-- Offline tests: the prune of a bucket runs again at its next access.
function UsualPrice.ResetForTests()
	pruned = {}
end

-- The client sets this addon's saved globals after its files run and before ADDON_LOADED: the store is bound here, once
-- per session. Another addon's ADDON_LOADED is not this one's.
if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("ADDON_LOADED", function(_, addonName)
		if addonName ~= Agio.HistoryStore.ADDON_NAME or bound then
			return
		end
		bound = true
		pruned = {}
		if type(_G[STORE_NAME]) ~= "table" then
			_G[STORE_NAME] = {}
		end
	end)
end

return UsualPrice
