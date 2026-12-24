local Agio = _G.Agio or {}
_G.Agio = Agio

-- Farm history (Agio.FarmHistory, module Agio_Farm): every farm session that ends (Reset, or logout) is archived here, so
-- the farming tab of the Dashboard shows the sessions of the retention window. It is stored in AgioFarmDB, the saved
-- variables of this addon (state, not a preference): AgioDB holds none of it.
--
-- Compact storage: one string per archived session, its ten fields separated by "|":
--   id | startedAt | endedAt | durationSeconds | money | itemsValue | total | itemCount | character | items
-- `character` is the registry key of the character ("Name-Realm", "" when unknown; a key never holds "|"). `items` is the
-- packed per-item grouping: "itemID:qty:value" entries separated by ";", copper values, the most valuable first. Only item
-- keys "i:<id>" are packed. Numbers are decimal integers. The day is not stored: it is the local day of startedAt.
--
-- Retention: the data retention preference (Core/DataRetention.lua, read at login) sets the window. Sessions that started more
-- than that many days before now are pruned once at login (logged at info); "forever" prunes nothing (logged as skipped).
-- A malformed entry is kept, never pruned. Periods are the Dashboard's keys "1D", "7D", "30D" and "90D" only; an unknown key
-- reads as "30D", the Dashboard's default.
--


local LocalTime = Agio.LocalTime

local FarmHistory = {}
Agio.FarmHistory = FarmHistory

local LOG = "farm"
local SCHEMA = 1
local SECONDS_PER_DAY = 86400
local FIELDS = 10
local FIELD_SEP = "|"
local ITEM_SEP = ";"
-- The per-hour figure of a session, a day or a period needs a minute of running time (same rule as the live session).
local MIN_RATE_SEC = 60
local PERIODS = { ["1D"] = true, ["7D"] = true, ["30D"] = true, ["90D"] = true }

--- The retention window in days, from the data retention preference (Agio.DataRetention); nil when kept forever.
---@return integer|nil
local function RetentionDays()
	return Agio.DataRetention.Days(Agio.Config.Get("dataRetention"))
end

---@return table the store (AgioFarmDB), created on first use
local function Store()
	local db = _G.AgioFarmDB
	if type(db) ~= "table" then
		db = {}
		_G.AgioFarmDB = db
	end
	if type(db.sessions) ~= "table" then
		db.sessions = {}
	end
	db.schema = SCHEMA
	db.lastId = tonumber(db.lastId) or 0
	return db
end

local function Num(v)
	return tonumber(v) or 0
end

local function Now(nowSec)
	if type(nowSec) == "number" then
		return nowSec
	end
	return Agio.Client.Time()
end

-- Copper per running hour, 0 under a minute.
local function RateOf(total, durationSeconds)
	if Num(durationSeconds) >= MIN_RATE_SEC then
		return math.floor(Num(total) * 3600 / Num(durationSeconds))
	end
	return 0
end

-- One entry per item key: the quantity and the copper value of every loot of that item, the most valuable first.
local function Group(items)
	local byKey, out = {}, {}
	for i = 1, #(items or {}) do
		local it = items[i]
		if type(it) == "table" and type(it.itemKey) == "string" and it.itemKey:match("^i:%d+$") then
			local g = byKey[it.itemKey]
			if not g then
				g = { itemKey = it.itemKey, qty = 0, value = 0 }
				byKey[it.itemKey] = g
				out[#out + 1] = g
			end
			g.qty = g.qty + Num(it.qty)
			g.value = g.value + Num(it.value)
		end
	end
	table.sort(out, function(a, b)
		if a.value ~= b.value then
			return a.value > b.value
		end
		return a.itemKey < b.itemKey
	end)
	return out
end

-- The packed form of grouped items ("itemID:qty:value;..."). %.0f keeps large copper values exact.
local function Pack(groups)
	local parts = {}
	for i = 1, #groups do
		local id = type(groups[i].itemKey) == "string" and groups[i].itemKey:match("^i:(%d+)") or nil
		if id then
			parts[#parts + 1] = string.format("%s:%.0f:%.0f", id, groups[i].qty, groups[i].value)
		end
	end
	return table.concat(parts, ITEM_SEP)
end

-- The grouped items of a packed string, in its order (the most valuable first). Malformed entries are skipped.
local function Unpack(packed)
	local out = {}
	if type(packed) ~= "string" or packed == "" then
		return out
	end
	for entry in packed:gmatch("[^;]+") do
		local id, qty, value = entry:match("^(%d+):(%d+):(%d+)$")
		if id then
			out[#out + 1] = { itemKey = "i:" .. id, qty = tonumber(qty), value = tonumber(value) }
		end
	end
	return out
end

-- A character key as one field: the separator cannot appear in it.
local function KeyField(key)
	if type(key) ~= "string" then
		return ""
	end
	return (key:gsub("|", ""))
end

-- Splits a line on FIELD_SEP, keeping the empty fields (string.gmatch would drop them).
local function Split(s)
	local parts, pos = {}, 1
	while true do
		local i = string.find(s, FIELD_SEP, pos, true)
		if not i then
			parts[#parts + 1] = string.sub(s, pos)
			return parts
		end
		parts[#parts + 1] = string.sub(s, pos, i - 1)
		pos = i + 1
	end
end

---@param r table a record (see the fields of the header)
---@return string the stored line
local function Encode(r)
	return table.concat({
		string.format("%.0f", Num(r.id)),
		string.format("%.0f", Num(r.startedAt)),
		string.format("%.0f", Num(r.endedAt)),
		string.format("%.0f", Num(r.durationSeconds)),
		string.format("%.0f", Num(r.money)),
		string.format("%.0f", Num(r.itemsValue)),
		string.format("%.0f", Num(r.total)),
		string.format("%.0f", Num(r.itemCount)),
		KeyField(r.character),
		r.items or "",
	}, FIELD_SEP)
end

---@param line any a stored line
---@return table|nil record nil when the line is malformed
local function Decode(line)
	if type(line) ~= "string" then
		return nil
	end
	local p = Split(line)
	local id = tonumber(p[1])
	if #p ~= FIELDS or not id then
		return nil
	end
	return {
		id = id,
		startedAt = Num(p[2]),
		endedAt = Num(p[3]),
		durationSeconds = Num(p[4]),
		money = Num(p[5]),
		itemsValue = Num(p[6]),
		total = Num(p[7]),
		itemCount = Num(p[8]),
		character = p[9],
		items = p[10],
	}
end

-- The decoded records in storage order. A malformed line is skipped here and kept in the store.
local function Records()
	local out = {}
	local sessions = Store().sessions
	for i = 1, #sessions do
		local r = Decode(sessions[i])
		if r then
			out[#out + 1] = r
		end
	end
	return out
end

-- A session as the grid reads it: no item list. The character is the registry key of the session.
local function Row(r)
	return {
		id = r.id,
		startedAt = r.startedAt,
		endedAt = r.endedAt,
		durationSeconds = r.durationSeconds,
		money = r.money,
		itemsValue = r.itemsValue,
		total = r.total,
		itemCount = r.itemCount,
		goldPerHour = RateOf(r.total, r.durationSeconds),
		character = r.character,
	}
end

--- Archives one finished session with its full per-item grouping. A missing total is money + itemsValue; values are copper.
--- Only a session with value above 0 copper is stored. The stored record gets a stable id that is never reused.
---@param session table { startedAt, endedAt, durationSeconds, money, itemsValue, total?, itemCount, character?, items? }
---@return table|nil record the archived session including its items (unpacked), nil when the session has no start time or no value
function FarmHistory.Append(session)
	if type(session) ~= "table" or Num(session.startedAt) <= 0 then
		Agio.Log("warn", LOG, "history.rejected", "Session not archived: it has no start time")
		return nil
	end
	local startedAt = Num(session.startedAt)
	local money = Num(session.money)
	local itemsValue = Num(session.itemsValue)
	local total = session.total ~= nil and Num(session.total) or (money + itemsValue)
	if total <= 0 then
		Agio.Log("warn", LOG, "history.rejected", "Session not archived: it has no value", { reason = "no_value" })
		return nil
	end
	local store = Store()
	store.lastId = store.lastId + 1
	local record = {
		id = store.lastId,
		startedAt = startedAt,
		endedAt = math.max(startedAt, Num(session.endedAt)),
		durationSeconds = Num(session.durationSeconds),
		money = money,
		itemsValue = itemsValue,
		total = total,
		itemCount = Num(session.itemCount),
		character = KeyField(session.character),
		items = Pack(Group(session.items)),
	}
	store.sessions[#store.sessions + 1] = Encode(record)
	Agio.Log("info", LOG, "history.appended", "Farm session archived", {
		id = record.id,
		total = record.total,
		durationSeconds = record.durationSeconds,
		items = #Unpack(record.items),
	})
	local copy = Row(record)
	copy.items = Unpack(record.items)
	return copy
end

--- Drops the sessions that started more than the retention window (the data retention preference) before nowSec. A session
--- that started exactly at the limit is kept, and a malformed line is kept too. "forever" drops nothing (logged as skipped).
--- Runs once at login; logs how many were pruned.
---@param nowSec number|nil defaults to the client clock
---@return integer pruned
function FarmHistory.Prune(nowSec)
	local store = Store()
	local days = RetentionDays()
	if days == nil then
		Agio.Log("info", LOG, "history.pruneSkipped", "Farm history kept forever, nothing pruned", {
			retention = Agio.DataRetention.FOREVER,
			kept = #store.sessions,
		})
		return 0
	end
	local cutoff = Now(nowSec) - days * SECONDS_PER_DAY
	local kept, pruned = {}, 0
	for i = 1, #store.sessions do
		local r = Decode(store.sessions[i])
		if r and r.startedAt < cutoff then
			pruned = pruned + 1
		else
			kept[#kept + 1] = store.sessions[i]
		end
	end
	store.sessions = kept
	Agio.Log("info", LOG, "history.pruned", "Farm history pruned to the retention window", {
		pruned = pruned,
		kept = #kept,
		retentionDays = days,
	})
	return pruned
end

-- The period key of a Dashboard range: one of 1D, 7D, 30D, 90D; anything else is 30D.
local function PeriodKey(range)
	if PERIODS[range] then
		return range
	end
	return "30D"
end

-- The archived sessions that started at or after the period's cutoff, oldest first.
local function InPeriod(range, nowSec)
	local cutoff = LocalTime.PeriodCutoff(PeriodKey(range), Now(nowSec))
	local out = {}
	local list = Records()
	for i = 1, #list do
		if list[i].startedAt >= cutoff then
			out[#out + 1] = list[i]
		end
	end
	return out
end

-- Totals of a list of stored sessions: the average gold per hour is the total over the running hours (weighted by time).
local function Totals(list)
	local row = { sessions = 0, durationSeconds = 0, money = 0, itemsValue = 0, total = 0 }
	for i = 1, #list do
		local s = list[i]
		row.sessions = row.sessions + 1
		row.durationSeconds = row.durationSeconds + Num(s.durationSeconds)
		row.money = row.money + Num(s.money)
		row.itemsValue = row.itemsValue + Num(s.itemsValue)
		row.total = row.total + Num(s.total)
	end
	row.averageGoldPerHour = RateOf(row.total, row.durationSeconds)
	return row
end

--- The sessions of a period for the grid, newest first, WITHOUT their item lists (use GetSessionItems for those).
--- Each row: { id, startedAt, endedAt, durationSeconds, money, itemsValue, total, itemCount, goldPerHour, character }.
---@param range string|nil "1D" | "7D" | "30D" | "90D" (unknown is "30D")
---@param nowSec number|nil the instant the period ends at (defaults to the client clock)
---@return table[]
function FarmHistory.GetSessions(range, nowSec)
	local list = InPeriod(range, nowSec)
	local out = {}
	for i = 1, #list do
		out[i] = Row(list[i])
	end
	table.sort(out, function(a, b)
		if a.startedAt ~= b.startedAt then
			return a.startedAt > b.startedAt
		end
		return a.id > b.id
	end)
	return out
end

--- The grouped items of one archived session: one entry per item key { itemKey, qty, value (copper total) }, the most
--- valuable first. An unknown id gives an empty list.
---@param id number the session id from GetSessions
---@return table[]
function FarmHistory.GetSessionItems(id)
	local list = Records()
	for i = 1, #list do
		if list[i].id == id then
			return Unpack(list[i].items)
		end
	end
	return {}
end

--- One row per local day that has sessions in the period, oldest day first:
---   { day, sessions, durationSeconds, money, itemsValue, total, averageGoldPerHour }
--- A session counts on the day it started. Copper numbers only.
---@param range string|nil
---@param nowSec number|nil
---@return table[]
function FarmHistory.GetDailySummary(range, nowSec)
	local byDay, days = {}, {}
	local list = InPeriod(range, nowSec)
	for i = 1, #list do
		local day = LocalTime.DayOf(Num(list[i].startedAt))
		if not byDay[day] then
			byDay[day] = {}
			days[#days + 1] = day
		end
		byDay[day][#byDay[day] + 1] = list[i]
	end
	table.sort(days)
	local out = {}
	for i = 1, #days do
		local row = Totals(byDay[days[i]])
		row.day = days[i]
		out[i] = row
	end
	return out
end

--- The totals of the whole period: { sessions, durationSeconds, money, itemsValue, total, averageGoldPerHour }. A period
--- with no sessions gives zeros.
---@param range string|nil
---@param nowSec number|nil
---@return table
function FarmHistory.GetPeriodSummary(range, nowSec)
	return Totals(InPeriod(range, nowSec))
end

-- At login: the history is pruned to the retention window.
Agio.OnReady(function()
	FarmHistory.Prune()
end)

FarmHistory.PackForTests = Pack
FarmHistory.UnpackForTests = Unpack

return FarmHistory
