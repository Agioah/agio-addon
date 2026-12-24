-- Offline tests for the accounting ledger read by period (Agio.AccountingLedger, Core/AccountingLedger.lua): a range read
-- decodes only the days it asks for and gives the movements of the full read filtered by day; a kind read decodes only the
-- days that hold the kind; the decoded days are released when the Accounting window closes (logged at debug with the day
-- count) and after the idle time without a read (a C_Timer check); a write touches only the day it changes. Loaded by
-- tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local L = Agio.AccountingLedger

local FIRST_DAY = 100
local LAST_DAY = 110
local DAY_SEC = 86400

-- A store with a sale and a buy on every day of FIRST_DAY..LAST_DAY. The store is a plain table: the ledger needs no client.
-- The cache is emptied at the end, so a test starts with nothing decoded.
local function Store()
	local acc = {}
	for day = FIRST_DAY, LAST_DAY do
		local base = day * DAY_SEC
		L.Append(acc, {
			ts = base + 60, day = day, char = "Ana-Realm", kind = "sale", itemKey = "i:2589", name = "Linen",
			qty = 2, unitPrice = 50, total = 100 + day, consignment = 5,
		})
		L.Append(acc, {
			ts = base + 120, day = day, char = "Ana-Realm", kind = "buy", itemKey = "i:2592", name = "Wool",
			qty = 1, unitPrice = 30, total = 30, deposit = 0, source = "ah",
		})
	end
	L.ResetForTests()
	return acc
end

-- Every field of an entry as one text, so two entries compare field by field.
local function Describe(e)
	local parts = {}
	for k, v in pairs(e) do
		parts[#parts + 1] = tostring(k) .. "=" .. tostring(v)
	end
	table.sort(parts)
	return table.concat(parts, ";")
end

-- Captures the log calls of fn: returns the list of { level, event, data } recorded while it runs.
local function Capture(fn)
	local captured = {}
	local realLog = Agio.Log
	Agio.Log = function(level, mod, evt, msg, data, ...)
		captured[#captured + 1] = { level = level, event = evt, data = data }
		return realLog(level, mod, evt, msg, data, ...)
	end
	local ok, err = pcall(fn)
	Agio.Log = realLog
	if not ok then
		error(err, 0)
	end
	return captured
end

Test("Accounting ledger range read: decodes only the days asked for, and gives the full read's movements of those days", function()
	local acc = Store()
	local range = L.EntriesBetween(acc, 103, 105)
	AssertEq(#range, 6, "two movements on each of the three days")
	AssertEq(L.CachedDays(acc), 3, "only the three days of the range are decoded")
	for i = 1, #range do
		AssertTrue(range[i].day >= 103 and range[i].day <= 105, "every movement is inside the range")
	end

	local full = L.Entries(acc)
	AssertEq(#full, 22, "the full read has every movement")
	local expected = {}
	for i = 1, #full do
		if full[i].day >= 103 and full[i].day <= 105 then
			expected[#expected + 1] = full[i]
		end
	end
	AssertEq(#range, #expected, "the range has the movements of the full read filtered by day")
	for i = 1, #range do
		AssertEq(Describe(range[i]), Describe(expected[i]), "the same entry, field by field, in the same order")
	end
end)

Test("Accounting ledger range read: open bounds, empty ranges and days with no movement", function()
	local acc = Store()
	AssertEq(#L.EntriesBetween(acc, LAST_DAY, nil), 2, "from the last day to the end: one day")
	AssertEq(#L.EntriesBetween(acc, nil, FIRST_DAY), 2, "up to the first day")
	AssertEq(#L.EntriesBetween(acc, 500, nil), 0, "a range after the store is empty")
	AssertEq(#L.DayEntries(acc, 500), 0, "a day with no movement reads as an empty list")
	AssertEq(L.CachedDays(acc), 2, "the two days read are the only ones decoded (the empty day is not cached)")
	AssertEq(#L.DayKeys(acc), 11, "the day keys are listed without decoding")
	AssertEq(L.DayKeys(acc)[1], FIRST_DAY, "the day keys are oldest first")
	AssertEq(L.CachedDays(acc), 2, "listing the day keys decodes nothing")
end)

Test("Accounting ledger kind read: decodes only the days whose text holds the kind", function()
	local acc = Store()
	L.Append(acc, {
		ts = 105 * DAY_SEC + 200, day = 105, char = "Ana-Realm", kind = "post", itemKey = "i:2589", name = "Linen",
		qty = 1, deposit = 20,
	})
	L.ResetForTests()
	local posts = L.EntriesOfKind(acc, "post")
	AssertEq(#posts, 1, "one posting in the store")
	AssertEq(posts[1].day, 105, "the posting is on its day")
	AssertEq(posts[1].kind, "post", "the entry is the posting")
	AssertEq(L.CachedDays(acc), 1, "only the day with a posting is decoded")
	AssertEq(#L.EntriesOfKind(acc, "expire"), 0, "no expiration in the store")
	AssertEq(L.CachedDays(acc), 1, "a kind no day holds decodes no day")
end)

Test("Accounting ledger cache: released when the Accounting window closes, logged at debug with the day count", function()
	local acc = Store()
	L.EntriesBetween(acc, 100, 104)
	AssertEq(L.CachedDays(acc), 5, "five days decoded")
	local released = 0
	local captured = Capture(function()
		released = L.Release("window.closed")
	end)
	AssertEq(released, 5, "the five decoded days are released")
	AssertEq(L.CachedDays(acc), 0, "nothing is held once the window closed")
	local found = false
	for i = 1, #captured do
		local c = captured[i]
		if c.event == "ledger.cache.released" then
			found = true
			AssertEq(c.level, "debug", "the release is logged at debug")
			AssertEq(c.data.days, 5, "the log carries the day count")
			AssertEq(c.data.reason, "window.closed", "the log carries the reason")
		end
	end
	AssertTrue(found, "the release is logged")

	local none = Capture(function()
		AssertEq(L.Release("window.closed"), 0, "releasing an empty cache releases nothing")
	end)
	AssertEq(#none, 0, "and logs nothing")
end)

Test("Accounting ledger cache: released after the idle time without a read, by a C_Timer check that re-arms", function()
	local acc = Store()
	local realGetTime, realTimer = _G.GetTime, _G.C_Timer
	local now = 1000
	local pending = {}
	_G.GetTime = function() return now end
	_G.C_Timer = { After = function(delay, fn) pending[#pending + 1] = { delay = delay, fn = fn } end }
	-- Runs the checks armed so far; a check may arm the next one.
	local function Fire()
		local list = pending
		pending = {}
		for i = 1, #list do
			list[i].fn()
		end
	end

	local ok, err = pcall(function()
		local captured = Capture(function()
			L.EntriesBetween(acc, 100, 102)
			AssertEq(#pending, 1, "one idle check is armed by the read")
			AssertEq(pending[1].delay, 300, "it runs after the 300 seconds without a read")

			now = 1200
			Fire()
			AssertEq(L.CachedDays(acc), 3, "not released before the idle time")
			AssertEq(#pending, 1, "the check is armed again")
			AssertEq(pending[1].delay, 100, "for the 100 seconds left")

			now = 1300
			Fire()
			AssertEq(L.CachedDays(acc), 0, "released after 300 seconds without a read")
			AssertEq(#pending, 0, "no check is armed when nothing is held")
		end)
		local found = false
		for i = 1, #captured do
			local c = captured[i]
			if c.event == "ledger.cache.released" then
				found = true
				AssertEq(c.data.reason, "idle", "the log names the idle release")
				AssertEq(c.data.days, 3, "the log carries the three days released")
			end
		end
		AssertTrue(found, "the idle release is logged")
	end)
	_G.GetTime, _G.C_Timer = realGetTime, realTimer
	L.ResetForTests()
	if not ok then
		error(err, 0)
	end
end)

Test("Accounting ledger cache: a read keeps the idle check from releasing the days early", function()
	local acc = Store()
	local realGetTime, realTimer = _G.GetTime, _G.C_Timer
	local now = 1000
	local pending = {}
	_G.GetTime = function() return now end
	_G.C_Timer = { After = function(delay, fn) pending[#pending + 1] = { delay = delay, fn = fn } end }
	local ok, err = pcall(function()
		L.EntriesBetween(acc, 100, 100)
		now = 1250
		L.EntriesBetween(acc, 100, 100)
		local list = pending
		pending = {}
		for i = 1, #list do
			list[i].fn()
		end
		AssertEq(L.CachedDays(acc), 1, "the read at 1250 counts: 300 seconds have not passed since it")
	end)
	_G.GetTime, _G.C_Timer = realGetTime, realTimer
	L.ResetForTests()
	if not ok then
		error(err, 0)
	end
end)

Test("Accounting ledger writes: an append keeps every other day decoded, and an in-place change is stored in its day", function()
	local acc = Store()
	L.EntriesBetween(acc, 100, 102)
	local day100 = L.DayEntries(acc, 100)
	local day101 = L.DayEntries(acc, 101)

	L.Append(acc, {
		ts = 102 * DAY_SEC + 500, day = 102, char = "Ana-Realm", kind = "sale", itemKey = "i:2589", name = "Linen",
		qty = 1, total = 60,
	})
	AssertTrue(L.DayEntries(acc, 100) == day100, "the day before keeps its decoded list")
	AssertTrue(L.DayEntries(acc, 101) == day101, "a day the append does not touch keeps its decoded list")
	AssertEq(#L.DayEntries(acc, 102), 3, "the appended movement is in its day")

	day101[1].matched = 1
	L.Changed(acc, 101)
	L.Release("test")
	AssertEq(L.DayEntries(acc, 101)[1].matched, 1, "the in-place change is stored in the day text")
end)

Test("Accounting ledger removal: a day that loses nothing is not decoded again, the day that loses a movement is cached", function()
	local acc = Store()
	L.EntriesBetween(acc, 100, 100)
	local day100 = L.DayEntries(acc, 100)
	local removed = L.RemoveWhere(acc, function(e)
		return e.day == 101 and e.kind == "buy"
	end)
	AssertEq(removed, 1, "one buy of day 101 is removed")
	AssertTrue(L.DayEntries(acc, 100) == day100, "the day that loses nothing keeps its decoded list")
	AssertEq(#L.EntriesBetween(acc, 101, 101), 1, "day 101 keeps its sale")
	AssertEq(L.CachedDays(acc), 2, "only the read day and the changed day are held")
end)

Test("Accounting ledger: a released day decodes again to the same movements", function()
	local acc = Store()
	local before = {}
	for _, e in ipairs(L.Entries(acc)) do
		before[#before + 1] = Describe(e)
	end
	L.Release("window.closed")
	local after = L.Entries(acc)
	AssertEq(#after, #before, "the same number of movements")
	for i = 1, #after do
		AssertEq(Describe(after[i]), before[i], "the same movement after the release")
	end
end)
end
