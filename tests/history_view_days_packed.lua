-- Offline tests for the packed view days of the history request list (Agio.HistoryWanted, Core/HistoryWanted.lua): an item's
-- view days are one string of UTC day keys joined by ","; the days survive a save; the prune drops the days older than the
-- window and the items left without one. Loaded by tests/run.lua, which passes its helpers in.
return function(Test, AssertEq, AssertTrue)
local Agio = _G.Agio
local HW = Agio.HistoryWanted
local HS = Agio.HistoryStore
local H = Agio.History365

local function Fresh()
	_G.AgioDB = nil
	Agio.db = nil
	Agio.Config.Init()
	_G.AgioHistoryStore = nil
	Agio.historyDB = nil
	H.ResetLRU()
end

-- Captures the log calls of fn: returns the list of { event, data } recorded while it runs.
local function Capture(fn)
	local captured = {}
	local realLog = Agio.Log
	Agio.Log = function(level, mod, evt, msg, data, ...)
		captured[#captured + 1] = { event = evt, data = data }
		return realLog(level, mod, evt, msg, data, ...)
	end
	local ok, err = pcall(fn)
	Agio.Log = realLog
	if not ok then
		error(err, 0)
	end
	return captured
end

Test("Packed view days: a view appends its day to the item's string, and a day counts once", function()
	Fresh()
	local today = HS.TodayKey()
	AssertEq(HW.MarkViewed("i:880201", today - 2), true, "the view is recorded")
	HW.MarkViewed("i:880201", today)
	HW.MarkViewed("i:880201", today)
	AssertEq(Agio.db.viewedDays["i:880201"], (today - 2) .. "," .. today, "one string of the days, in the order of the views")
	AssertEq(HW.CountViewDays(Agio.db.viewedDays["i:880201"], today), 2, "two distinct days")
end)

Test("Packed view days: a view whose day is not a number records nothing", function()
	Fresh()
	AssertEq(HW.MarkViewed("i:880202", "not a day"), false, "a day that is not a number, nothing recorded")
	AssertEq(Agio.db.viewedDays and Agio.db.viewedDays["i:880202"], nil, "the item has no days")
end)

Test("Packed view days: the string reads back to its days, and garbage between the separators is skipped", function()
	local today = HS.TodayKey()
	local set = HW.ViewDaySet(today .. ",,x," .. (today - 4) .. ",")
	AssertEq(set[today], true, "the first day is read")
	AssertEq(set[today - 4], true, "a day after an empty field is read")
	local count = 0
	for _ in pairs(set) do
		count = count + 1
	end
	AssertEq(count, 2, "the empty field and the text that is not a number add no day")
	AssertEq(next(HW.ViewDaySet(nil)), nil, "nothing stored gives no day")
end)

Test("Packed view days: the days survive a save, and a second save writes the same string", function()
	Fresh()
	local today = HS.TodayKey()
	for _, day in ipairs({ today, today - 1, today - 2 }) do
		HW.MarkViewed("i:880205", day)
	end
	local wanted = HW.Write()
	AssertEq(wanted.items[880205], "viewed", "three view days in the window make the item viewed")
	local afterFirst = Agio.db.viewedDays["i:880205"]
	AssertEq(type(afterFirst), "string", "the save keeps the item packed")
	HW.Write()
	AssertEq(Agio.db.viewedDays["i:880205"], afterFirst, "a second save writes the same string")
	AssertEq(HW.CountViewDays(Agio.db.viewedDays["i:880205"], today), 3, "the three days are still there")
end)

Test("Packed view days: the save prunes the old days of the strings, drops an item left without a day, and logs the count", function()
	Fresh()
	local today = HS.TodayKey()
	Agio.db.viewedDays = {
		-- a packed string that is all too old
		["i:880207"] = (today - 15) .. "," .. (today - 14),
		-- a packed string that is kept
		["i:880208"] = (today - 13) .. "," .. today,
	}
	local captured = Capture(function()
		HW.Write()
	end)
	AssertEq(Agio.db.viewedDays["i:880207"], nil, "an item with no day in the window is dropped")
	AssertEq(Agio.db.viewedDays["i:880208"], (today - 13) .. "," .. today, "the days in the window are kept as they are")

	local pruned = nil
	for i = 1, #captured do
		if captured[i].event == "wanted.written" then
			pruned = captured[i].data.prunedViewDays
		end
	end
	AssertEq(pruned, 2, "the two days of the string were pruned")
end)

Test("Packed view days: a view day 14 days back does not count and is pruned at save", function()
	Fresh()
	local today = HS.TodayKey()
	HW.MarkViewed("i:880209", today - 14)
	HW.MarkViewed("i:880209", today - 13)
	AssertEq(HW.CountViewDays(Agio.db.viewedDays["i:880209"], today), 1, "the 14th day back does not count")
	HW.Write()
	AssertEq(Agio.db.viewedDays["i:880209"], (today - 13) .. "", "the 14th day back is pruned, the 13th kept")
end)
end
