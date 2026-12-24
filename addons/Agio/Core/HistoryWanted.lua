local Agio = _G.Agio or {}
_G.Agio = Agio

-- Which items the Agio Sync pricebook history is asked for. The writer runs at logout and stores the list in
-- AgioDB.historyWanted (version 1, integer item ids as keys: the canonical key "i:<id>" only). The Agio Sync client reads it on its next run, so the
-- history of the items the player needs arrives after a /reload. Three classes, the strongest one wins per item:
--   requested  the player pressed "Request history" on the item chart (permanent: there is no unmark)
--   relevant   the item keeps a price history for the player: owned stock, a ledger movement in 90 days, a favorite,
--              a shopping list item or a sniper candidate (the sources of Agio.HistoryStore; the 14-day AH view mark is not one)
--   viewed     the item was viewed on at least VIEW_MIN_DAYS different UTC days in the last VIEW_WINDOW_DAYS days
-- The view days are kept in AgioDB.viewedDays: item key -> one string of UTC day keys joined by "," (packed, one string per
-- item).

local HistoryWanted = {}
Agio.HistoryWanted = HistoryWanted

HistoryWanted.VERSION = 1
HistoryWanted.VIEW_WINDOW_DAYS = 14
HistoryWanted.VIEW_MIN_DAYS = 3

-- A relevant item of the store is an item key of this shape (names and other keys are not sent to the pricebook).
local ITEM_KEY_PATTERN = "^i:(%d+)"

local RANK = { requested = 3, relevant = 2, viewed = 1 }

---@return number
local function NowMs()
	if type(_G.GetTime) == "function" then
		return math.floor(_G.GetTime() * 1000)
	end
	return 0
end

---@param raw any
---@return string|nil  the normalized item key, or nil
local function NormalizeItem(raw)
	if Agio.ItemKey and Agio.ItemKey.Normalize then
		return Agio.ItemKey.Normalize(raw)
	end
	return nil
end

---@return number  the current UTC day key
local function TodayKey()
	return Agio.HistoryStore.TodayKey()
end

---@return table|nil  the saved configuration table (AgioDB), nil before it is loaded
local function Saved()
	return Agio.db
end

-- The separator of the day keys of a packed item ("19000,19001").
local DAY_SEPARATOR = ","

--- The view days of an item as a set (day key -> true), read from its packed string. Only numeric day keys are kept.
---@param value string|nil  AgioDB.viewedDays[key]
---@return table<number, boolean> days
function HistoryWanted.ViewDaySet(value)
	local set = {}
	if type(value) == "string" then
		for text in value:gmatch("[^" .. DAY_SEPARATOR .. "]+") do
			local day = tonumber(text)
			if day then
				set[day] = true
			end
		end
	end
	return set
end

-- The packed string of a day set (the days in ascending order).
---@param set table<number, boolean>
---@return string
local function PackDays(set)
	local days = {}
	for day in pairs(set) do
		days[#days + 1] = day
	end
	table.sort(days)
	local parts = {}
	for i = 1, #days do
		parts[i] = tostring(days[i])
	end
	return table.concat(parts, DAY_SEPARATOR)
end

--- Records one view of an item on a UTC day (default today). A day counts once, however often the item is viewed. The days
--- of the item stay packed: the day is appended to its string unless the string already holds it.
---@param itemKey string|number|table
---@param dayKey number|nil
---@return boolean recorded
function HistoryWanted.MarkViewed(itemKey, dayKey)
	local key = NormalizeItem(itemKey)
	local db = Saved()
	local day = (dayKey == nil) and TodayKey() or tonumber(dayKey)
	if not key or not db or not day then
		return false
	end
	day = math.floor(day)
	db.viewedDays = db.viewedDays or {}
	local stored = db.viewedDays[key]
	local text = (type(stored) == "string") and stored or ""
	if text == "" then
		db.viewedDays[key] = tostring(day)
	elseif not (DAY_SEPARATOR .. text .. DAY_SEPARATOR):find(DAY_SEPARATOR .. tostring(day) .. DAY_SEPARATOR, 1, true) then
		db.viewedDays[key] = text .. DAY_SEPARATOR .. tostring(day)
	else
		db.viewedDays[key] = text
	end
	return true
end

--- Marks an item as requested. The mark is permanent: nothing removes it.
---@param itemKey string|number|table
---@return boolean marked
function HistoryWanted.MarkRequested(itemKey)
	local key = NormalizeItem(itemKey)
	local db = Saved()
	if not key or not db then
		return false
	end
	db.historyRequested = db.historyRequested or {}
	db.historyRequested[key] = true
	return true
end

---@param itemKey string|number|table
---@return boolean
function HistoryWanted.IsRequested(itemKey)
	local key = NormalizeItem(itemKey)
	local db = Saved()
	return key ~= nil and db ~= nil and type(db.historyRequested) == "table" and db.historyRequested[key] == true
end

--- Number of distinct view days of an item inside the window ending today.
---@param days string|nil  the stored view days of the item (packed string)
---@param today number
---@return number
function HistoryWanted.CountViewDays(days, today)
	local count = 0
	for day in pairs(HistoryWanted.ViewDaySet(days)) do
		local age = today - day
		if age >= 0 and age < HistoryWanted.VIEW_WINDOW_DAYS then
			count = count + 1
		end
	end
	return count
end

-- Drops the view days older than the window (kept at every save) and the items left without a day.
---@param db table
---@param today number
---@return number dropped  view days removed
local function PruneViews(db, today)
	local dropped = 0
	if type(db.viewedDays) ~= "table" then
		return dropped
	end
	for key, stored in pairs(db.viewedDays) do
		local kept, count = {}, 0
		for day in pairs(HistoryWanted.ViewDaySet(stored)) do
			local age = today - day
			if age < 0 or age >= HistoryWanted.VIEW_WINDOW_DAYS then
				dropped = dropped + 1
			else
				kept[day] = true
				count = count + 1
			end
		end
		if count == 0 then
			db.viewedDays[key] = nil
		else
			db.viewedDays[key] = PackDays(kept)
		end
	end
	return dropped
end

--- Writes AgioDB.historyWanted from the requested marks, the relevant items and the view days, and returns it. Runs
--- at PLAYER_LOGOUT. Logs the counts per class and how long it took.
---@return table|nil wanted  the written table, nil without saved data
function HistoryWanted.Write()
	local db = Saved()
	if not db then
		return nil
	end
	local t0 = NowMs()
	local today = TodayKey()
	local pruned = PruneViews(db, today)

	local items = {}
	local counts = { requested = 0, relevant = 0, viewed = 0 }
	-- The list is keyed by the item id as an integer (the contract the app reads); the canonical key i:<id> gives the id.
	local function put(raw, class)
		local key = NormalizeItem(raw)
		local id = key and tonumber(key:match(ITEM_KEY_PATTERN))
		if id and (items[id] == nil or RANK[class] > RANK[items[id]]) then
			items[id] = class
		end
	end

	for key in pairs(db.historyRequested or {}) do
		put(key, "requested")
	end
	-- The 14-day AH view mark is a source of the store too, but it is not a reason for the writer: the viewed class
	-- below counts the real view days.
	for key in pairs(Agio.HistoryStore.BuildRelevance({ viewed = true })) do
		put(key, "relevant")
	end
	for key, days in pairs(db.viewedDays or {}) do
		if HistoryWanted.CountViewDays(days, today) >= HistoryWanted.VIEW_MIN_DAYS then
			put(key, "viewed")
		end
	end

	for _, class in pairs(items) do
		counts[class] = counts[class] + 1
	end
	db.historyWanted = {
		version = HistoryWanted.VERSION,
		writtenAt = (_G.time and _G.time()) or 0,
		items = items,
	}
	Agio.Log("info", "history", "wanted.written", "History request list written at logout", {
		items = counts.requested + counts.relevant + counts.viewed,
		requested = counts.requested,
		relevant = counts.relevant,
		viewed = counts.viewed,
		prunedViewDays = pruned,
	}, math.max(0, NowMs() - t0))
	return db.historyWanted
end

if Agio.Events and Agio.Events.RegisterWoWEvent then
	Agio.Events.RegisterWoWEvent("PLAYER_LOGOUT", function()
		Agio.SafeCall("history", "wanted.write", HistoryWanted.Write)
	end)
end

return HistoryWanted
