local Agio = _G.Agio or {}
_G.Agio = Agio

-- The last known unit buyout of an item in each auction house (the three houses: horde, alliance and neutral), the
-- player's own house included. Only the last value is kept, with the time it was read: no history and no series. The
-- player's price history (Core/PriceLatest.lua and the history addon) keeps its own writes for the own house, as before;
-- this store only adds the timed last value, so the house prices of the side panel and of the Buy list can show the
-- real age of a reading. Entries older than 90 days are dropped (once per bucket and session, see Prune).
-- Each entry is one packed string, "<copper>:<time>" (the copper and the time as numbers):
--   AgioDB.houseLatest["<region>.<ruleset>.<house>"][itemId] = "<copper>:<time>"
-- An empty answer (a search that found no stock) is kept as an absence in the same bucket: "-:<time>", no copper.
-- A later reading of the item replaces it. The time of the last completed Full Scan of each house is kept apart, so that
-- the Full Scan's items are never mixed with the bucket that Prune iterates:
--   AgioDB.houseFullScan["<region>.<ruleset>.<house>"] = unixSec
-- The region and ruleset are the active scope (Bridge.GetActiveRegionRuleset), so a store of another realm never mixes in.

local HouseLatest = {}
Agio.HouseLatest = HouseLatest

local HOUSE_KEYS = { horde = true, alliance = true, neutral = true }
local RETENTION_SEC = 90 * 86400
-- Buckets already pruned in this session, by bucket name.
local pruned = {}

-- The packed form of one reading and of one absence. %.17g writes a number that reads back to the same number.
---@param copper number
---@param atSec number
---@return string
local function PackReading(copper, atSec)
	return string.format("%.17g:%.17g", copper, atSec)
end

---@param atSec number
---@return string
local function PackAbsence(atSec)
	return string.format("-:%.17g", atSec)
end

-- Reads one stored entry ("<copper>:<time>" or "-:<time>"). Returns the copper (nil for an absence or an unknown value),
-- the time (nil when it is not a number) and whether the entry is an absence.
---@param entry any
---@return number|nil copper
---@return number|nil time
---@return boolean none
local function ReadEntry(entry)
	if type(entry) == "string" then
		local sep = string.find(entry, ":", 1, true)
		if not sep then
			return nil, nil, false
		end
		local time = tonumber(string.sub(entry, sep + 1))
		local copperText = string.sub(entry, 1, sep - 1)
		if copperText == "-" then
			return nil, time, true
		end
		return tonumber(copperText), time, false
	end
	return nil, nil, false
end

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

-- The numeric item id of an item key, nil when the key names no item.
---@param itemKey any
---@return number|nil
local function ItemIdOf(itemKey)
	return Agio.ItemKey and Agio.ItemKey.ToID(itemKey) or nil
end

-- The full normalized key of an item ("i:<id>" or "i:<id>:<suffix>"). A random-enchant item keeps its own reading: two
-- rings with different stats must never share a price.
local function KeysOf(itemKey)
	return Agio.ItemKey and Agio.ItemKey.Normalize(itemKey) or nil
end

-- Drops the readings older than RETENTION_SEC (and any entry without a valid time or copper) from one bucket. Runs once
-- per bucket and session, at its first access, and logs one info line with the count removed, kept and the duration. No
-- per-item log.
---@param name string  the bucket name ("<region>.<ruleset>.<house>")
---@param bucket table
local function Prune(name, bucket)
	if pruned[name] then
		return
	end
	pruned[name] = true
	local startMs = ClockMs()
	local cutoff = NowSec() - RETENTION_SEC
	local removed, kept = 0, 0
	for id, entry in pairs(bucket) do
		local copper, time, none = ReadEntry(entry)
		if type(entry) ~= "string" or time == nil or time < cutoff or (copper == nil and not none) then
			bucket[id] = nil
			removed = removed + 1
		else
			kept = kept + 1
		end
	end
	Agio.Log("info", "house", "latest.pruned", "Last house readings older than 90 days removed", {
		bucket = name,
		removed = removed,
		kept = kept,
	}, math.max(0, ClockMs() - startMs))
end

-- The name of one house in the active scope ("<region>.<ruleset>.<house>"), the key of its bucket and of its full scan
-- stamp. nil when the scope is unresolved.
---@param houseKey string
---@return string|nil
local function HouseName(houseKey)
	local bridge = Agio.MarketProvider
	local scope = bridge and type(bridge.GetActiveRegionRuleset) == "function" and bridge.GetActiveRegionRuleset() or nil
	if not scope then
		return nil
	end
	return scope .. "." .. houseKey
end

-- The bucket name of a house in the active scope, shared with Agio_History/UsualPrice.lua (the same scope rule for both stores).
HouseLatest.BucketName = HouseName

-- The saved bucket of one house in the active scope. nil while the saved data is not loaded or the scope is unresolved;
-- created on a write only. The first access of a bucket in a session prunes it.
---@param houseKey string
---@param create boolean
---@return table|nil
local function Bucket(houseKey, create)
	local db = Agio.db
	if type(db) ~= "table" then
		return nil
	end
	local name = HouseName(houseKey)
	if not name then
		return nil
	end
	if type(db.houseLatest) ~= "table" then
		if not create then
			return nil
		end
		db.houseLatest = {}
	end
	local bucket = db.houseLatest[name]
	if type(bucket) ~= "table" and create then
		bucket = {}
		db.houseLatest[name] = bucket
	end
	if type(bucket) ~= "table" then
		return nil
	end
	Prune(name, bucket)
	return bucket
end

--- Stores the last known unit buyout of an item in a house, read at atSec (now when nil). A later reading overwrites the
--- earlier one. Writes nothing and logs nothing per item. Returns false when nothing was stored (unknown house, no item,
--- no price, or no active scope).
---@param houseKey string  "horde" | "alliance" | "neutral"
---@param itemKey any  item key ("i:<id>") or item id
---@param copper number|nil  copper of the reading; a missing or non-positive one stores nothing
---@param atSec number|nil  unix seconds of the reading
---@return boolean stored
function HouseLatest.RecordFor(houseKey, itemKey, copper, atSec)
	local key = KeysOf(itemKey)
	local price = math.floor(tonumber(copper) or 0)
	if not HOUSE_KEYS[houseKey] or not key or price <= 0 then
		return false
	end
	local bucket = Bucket(houseKey, true)
	if not bucket then
		return false
	end
	bucket[key] = PackReading(price, tonumber(atSec) or NowSec())
	return true
end

--- The last known unit buyout of an item in a house: copper and the time it was read, or nil when none is known.
---@param houseKey string
---@param itemKey any
---@return number|nil copper
---@return number|nil time  unix seconds of the reading
function HouseLatest.Get(houseKey, itemKey)
	local key = KeysOf(itemKey)
	if not HOUSE_KEYS[houseKey] or not key then
		return nil, nil
	end
	local bucket = Bucket(houseKey, false)
	if type(bucket) ~= "table" then
		return nil, nil
	end
	local copper, time, none = ReadEntry(bucket[key])
	if none or copper == nil then
		return nil, nil
	end
	return copper, time
end

--- The plain item keys ("i:<id>") that have a stored reading in a house, sorted. Absence records and random-enchant items are
--- left out. With `anyOnly` it stops at the first one (to know whether the house has a reading at all).
---@param houseKey string
---@param anyOnly boolean|nil
---@return string[]
function HouseLatest.Keys(houseKey, anyOnly)
	local out = {}
	local bucket = HOUSE_KEYS[houseKey] and Bucket(houseKey, false) or nil
	if not bucket then
		return out
	end
	for key, entry in pairs(bucket) do
		if type(key) == "string" and key:match("^i:%d+$") and ReadEntry(entry) ~= nil then
			out[#out + 1] = key
			if anyOnly then
				return out
			end
		end
	end
	table.sort(out)
	return out
end

--- Stores that a search of a house found no stock of an item at atSec (now when nil): an absence record, with no copper. A
--- later reading of the item (RecordFor) replaces it. Returns false when nothing was stored (unknown house, no item, or no
--- active scope).
---@param houseKey string
---@param itemKey any
---@param atSec number|nil  unix seconds of the answer
---@return boolean stored
function HouseLatest.RecordAbsent(houseKey, itemKey, atSec)
	local key = KeysOf(itemKey)
	if not HOUSE_KEYS[houseKey] or not key then
		return false
	end
	local bucket = Bucket(houseKey, true)
	if not bucket then
		return false
	end
	bucket[key] = PackAbsence(tonumber(atSec) or NowSec())
	return true
end

--- The time of the absence record of an item in a house (see RecordAbsent), or nil when the item has none.
---@param houseKey string
---@param itemKey any
---@return number|nil time  unix seconds
function HouseLatest.GetAbsentAt(houseKey, itemKey)
	local key = KeysOf(itemKey)
	if not HOUSE_KEYS[houseKey] or not key then
		return nil
	end
	local bucket = Bucket(houseKey, false)
	if type(bucket) ~= "table" then
		return nil
	end
	local _, time, none = ReadEntry(bucket[key])
	if not none or time == nil then
		return nil
	end
	return time
end

--- Records the absence of an item in the open house (see RecordAbsent). Returns stored; nothing is stored when no house is
--- open. The player's own house is recorded too: an empty answer there is as much a fact about that house.
---@param itemKey any
---@return boolean stored
function HouseLatest.RouteAbsent(itemKey)
	local AH = Agio.AH
	local houseKey = AH and type(AH.GetOpenHouseKey) == "function" and AH.GetOpenHouseKey() or nil
	if not houseKey then
		return false
	end
	return HouseLatest.RecordAbsent(houseKey, itemKey)
end

--- Routes a reading of a browse, a search answer or the live minimum of the open house. The reading is stored for the open
--- house, the player's own one included. Returns two values:
---   routed: true when another house is open (the neutral one). The caller must then leave the player's price history
---     alone. false when the open house is the player's own, or when none is open.
---   stored: true when the reading was written to the store (see RecordFor).
--- When no house is open, nothing is stored and it returns false, false.
---@param itemKey any
---@param copper number|nil
---@return boolean routed
---@return boolean stored
function HouseLatest.RouteReading(itemKey, copper)
	local AH = Agio.AH
	local houseKey = AH and type(AH.GetOpenHouseKey) == "function" and AH.GetOpenHouseKey() or nil
	if not houseKey then
		return false, false
	end
	local stored = HouseLatest.RecordFor(houseKey, itemKey, copper)
	local own = AH.PlayerHouseKey()
	local routed = houseKey ~= own
	if routed then
		Agio.Log("debug", "house", "reading.routed", "Reading of another house kept as its last known price", {
			house = houseKey,
			item = ItemIdOf(itemKey) or "none",
			copper = math.floor(tonumber(copper) or 0),
			stored = stored,
		})
	end
	return routed, stored
end

--- Announces that the readings of a house changed: emits HOUSE_PRICES_UPDATED with { house, keys, source, at }. keys is an
--- array of item keys ("i:<id>"), or nil when every item of the house may have changed (a Full Scan). source is "search",
--- "browse" or "fullscan". Nothing is emitted for an unknown house.
---@param houseKey string  "horde" | "alliance" | "neutral"
---@param keys string[]|nil
---@param source "search"|"browse"|"fullscan"
function HouseLatest.Notify(houseKey, keys, source)
	if not HOUSE_KEYS[houseKey] then
		return
	end
	local events = Agio.Events
	local contracts = Agio.Contracts
	if not (events and type(events.Emit) == "function" and contracts and contracts.EVENTS) then
		return
	end
	events.Emit(contracts.EVENTS.HOUSE_PRICES_UPDATED, { house = houseKey, keys = keys, source = source, at = NowSec() })
end

--- Records that a Full Scan of a house completed at atSec: every item the scan found was stored with that time, so an item
--- of the house read before atSec was not listed by the scan. Returns false when nothing was stored (unknown house, no
--- saved data, or no active scope).
---@param houseKey string  "horde" | "alliance" | "neutral"
---@param atSec number  unix seconds the scan's readings were stored with
---@return boolean stored
function HouseLatest.MarkFullScan(houseKey, atSec)
	local db = Agio.db
	if not HOUSE_KEYS[houseKey] or type(db) ~= "table" then
		return false
	end
	local name = HouseName(houseKey)
	if not name then
		return false
	end
	if type(db.houseFullScan) ~= "table" then
		db.houseFullScan = {}
	end
	local at = tonumber(atSec) or NowSec()
	db.houseFullScan[name] = at
	Agio.Log("debug", "house", "fullscan.marked", "Full Scan of a house marked as completed", {
		house = houseKey,
		at = at,
	})
	return true
end

--- The time the last completed Full Scan of a house was stored with (see MarkFullScan), or nil when none is known.
---@param houseKey string
---@return number|nil unixSec
function HouseLatest.GetFullScanAt(houseKey)
	local db = Agio.db
	if not HOUSE_KEYS[houseKey] or type(db) ~= "table" or type(db.houseFullScan) ~= "table" then
		return nil
	end
	local name = HouseName(houseKey)
	local at = name and db.houseFullScan[name] or nil
	if type(at) ~= "number" then
		return nil
	end
	return at
end

--- Prunes every bucket of AgioDB.houseLatest (each once per session, see Prune), so old readings are removed at login and
--- not only when a house is first read. Returns the number of buckets visited.
---@return integer
function HouseLatest.PruneAll()
	local db = Agio.db
	if type(db) ~= "table" or type(db.houseLatest) ~= "table" then
		return 0
	end
	local count = 0
	for name, bucket in pairs(db.houseLatest) do
		if type(bucket) == "table" then
			Prune(name, bucket)
			count = count + 1
		end
	end
	return count
end

-- The login pass: every bucket is pruned a few seconds after the player enters the world, once per session.
local PRUNE_ALL_DELAY_S = 5
local pruneAllScheduled = false
if Agio.Events and type(Agio.Events.RegisterWoWEvent) == "function" then
	Agio.Events.RegisterWoWEvent("PLAYER_ENTERING_WORLD", function()
		if pruneAllScheduled then
			return
		end
		pruneAllScheduled = true
		local timer = _G.C_Timer
		if type(timer) ~= "table" or type(timer.After) ~= "function" then
			Agio.Log("warn", "house", "latest.pruneAll.unavailable", "The client has no timer: the last house readings are pruned on first use")
			return
		end
		timer.After(PRUNE_ALL_DELAY_S, function()
			Agio.SafeCall("house", "latest.pruneAll", HouseLatest.PruneAll)
		end)
	end)
end

--- Exports valid positive-price entries from the active house bucket as an array of
--- { itemID = number, itemSuffix = number, copper = number, atSec = number }.
---@return table[] rows
function HouseLatest.ExportActiveRows()
	local AH = Agio.AH
	local houseKey = AH and type(AH.GetOpenHouseKey) == "function" and AH.GetOpenHouseKey() or nil
	if not houseKey and AH and type(AH.PlayerHouseKey) == "function" then
		houseKey = AH.PlayerHouseKey()
	end
	if type(houseKey) ~= "string" or not HOUSE_KEYS[houseKey] then
		return {}
	end
	local bucket = Bucket(houseKey, false)
	if type(bucket) ~= "table" then
		return {}
	end
	local rows = {}
	for key, entry in pairs(bucket) do
		local copper, atSec, none = ReadEntry(entry)
		if not none and type(copper) == "number" and copper > 0 then
			local itemID, itemSuffix
			if type(key) == "number" then
				if key > 0 then
					itemID = math.floor(key)
					itemSuffix = 0
				end
			elseif type(key) == "string" then
				local idStr, sufStr = key:match("^i:(%d+):(%-?%d+)$")
				if not idStr then
					idStr = key:match("^i:(%d+)$")
				end
				if idStr then
					local parsed = tonumber(idStr)
					if parsed and parsed > 0 then
						itemID = math.floor(parsed)
						itemSuffix = tonumber(sufStr) or 0
					end
				end
			end
			if itemID then
				rows[#rows + 1] = {
					itemID = itemID,
					itemSuffix = itemSuffix,
					copper = copper,
					atSec = tonumber(atSec) or 0,
				}
			end
		end
	end
	return rows
end

-- Offline tests: the prune of a bucket runs again at its next access.
function HouseLatest.ResetForTests()
	pruned = {}
end

return HouseLatest
