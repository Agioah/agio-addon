-- Offline tests of the price-history relevance and loading (owner decisions 2026-12-01): only the relevant items keep a
-- history (owned stock, the ledger of 90 days, favorites, shopping lists, sniper items, items viewed in the Auction House
-- in 14 days); every item keeps its latest price in the core; names are not stored; the history addon loads on demand.
-- Loaded by tests/run.lua: assert(loadfile("../tests/history_relevance.lua"))()(Test, AssertEq, AssertTrue)
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local H = Agio.History365
	local S = Agio.HistoryStore
	local SERIES = "us.normal.horde"

	-- The items this file keeps relevant (the run's default rule keeps every item; this file narrows it, and restores it).
	local keep = {}
	S.RegisterRelevanceRule("tests", function(key) return keep[key] == true end)
	local function KeepOnly(list)
		keep = {}
		for _, k in ipairs(list) do
			keep[k] = true
		end
		S.InvalidateRelevance()
	end
	local function Fresh()
		_G.AgioHistoryStore = nil
		Agio.historyDB = nil
		H.ResetLRU()
		S.InvalidateRelevance()
	end
	local function Records(field, key)
		return H.ReadRecords(field, SERIES, key)
	end
	-- Whether the core knows an item's latest price, read through the core's own map.
	local function Latest(key)
		return Agio.PriceLatest.Get(key)
	end

	Test("Relevance: a relevant item keeps its day and its hour; another item keeps only its latest price", function()
		Fresh()
		KeepOnly({ "i:9001" })
		local today, now = H.TodayKey(), H.HourKey()
		H.RecordSnapshot("i:9001", 1000, 1100, nil, today)
		H.RecordSnapshot("i:9002", 2000, 2100, nil, today)
		H.FlushHourly()
		AssertTrue(Records("prices", "i:9001")[today] ~= nil, "the relevant item stores its day")
		AssertEq(next(Records("hourly", "i:9001")) ~= nil, true, "the relevant item stores its hour")
		AssertEq(Records("prices", "i:9002")[today], nil, "the other item stores no day")
		AssertEq(next(Records("hourly", "i:9002")), nil, "the other item stores no hour")
		AssertEq(Latest("i:9002").lowest, 2000, "the other item keeps its latest price in the core")
		AssertEq(Latest("i:9002").day, today, "the latest price is of today")
		AssertTrue(now ~= nil, "clock read")
	end)

	Test("Relevance: an item viewed in the Auction House stays relevant for 14 days, then not", function()
		Fresh()
		KeepOnly({})
		local today = H.TodayKey()
		H.MarkViewed("i:9003", today - 13)
		AssertEq(S.IsRelevant("i:9003"), true, "viewed 13 days ago: relevant")
		H.MarkViewed("i:9004", today - 14)
		S.InvalidateRelevance()
		AssertEq(S.IsRelevant("i:9004"), false, "viewed 14 days ago: not relevant")
		AssertEq(S.IsRelevant("i:9003"), true, "still relevant after the rebuild")
		H.MarkViewed("i:9004")
		AssertEq(S.IsRelevant("i:9004"), true, "a view today makes it relevant at once")
	end)

	Test("Relevance: the ledger of the last 90 days and the owned stock are relevant through the core sources", function()
		Fresh()
		KeepOnly({})
		if type(_G.time) ~= "function" then
			AssertTrue(true, "no clock in this run: the ledger window is not checked")
			return
		end
		local nowSec = _G.time()
		local acc = Agio.db.accounting
		-- The store as the ledger writes it today: day strings in ledgerDays, written through the ledger's own Append.
		local store = { ledgerDays = {} }
		Agio.AccountingLedger.Append(store, { itemKey = "i:9005", ts = nowSec - 10 * 86400, char = "A-r", kind = "sale", name = "x", qty = 1, unitPrice = 1, total = 1, deposit = 0 })
		Agio.AccountingLedger.Append(store, { itemKey = "i:9006", ts = nowSec - 91 * 86400, char = "A-r", kind = "sale", name = "x", qty = 1, unitPrice = 1, total = 1, deposit = 0 })
		Agio.db.accounting = store
		S.InvalidateRelevance()
		local recent = S.IsRelevant("i:9005")
		local old = S.IsRelevant("i:9006")
		Agio.db.accounting = acc
		S.InvalidateRelevance()
		AssertEq(recent, true, "a movement 10 days ago is relevant")
		AssertEq(old, false, "a movement 91 days ago is not relevant (the ledger keeps 90 days)")
	end)

	Test("Relevance: the 90-day edge is decided by the movement's instant, not by its day", function()
		Fresh()
		KeepOnly({})
		if type(_G.time) ~= "function" then
			AssertTrue(true, "no clock in this run: the ledger edge is not checked")
			return
		end
		local nowSec = _G.time()
		local acc = Agio.db.accounting
		local limit = nowSec - 90 * 86400
		local store = { ledgerDays = {} }
		-- One movement a minute inside the window, one a minute before it.
		Agio.AccountingLedger.Append(store, { itemKey = "i:9009", ts = limit + 60, char = "A-r", kind = "sale", name = "x", qty = 1, unitPrice = 1, total = 1, deposit = 0 })
		Agio.AccountingLedger.Append(store, { itemKey = "i:9010", ts = limit - 60, char = "A-r", kind = "sale", name = "x", qty = 1, unitPrice = 1, total = 1, deposit = 0 })
		Agio.db.accounting = store
		S.InvalidateRelevance()
		local inside = S.IsRelevant("i:9009")
		local outside = S.IsRelevant("i:9010")
		Agio.db.accounting = acc
		S.InvalidateRelevance()
		AssertEq(inside, true, "a movement a minute inside the 90-day window is relevant")
		AssertEq(outside, false, "a movement a minute before the 90-day window is not relevant")
	end)

	Test("Retention: an item that is no longer relevant and not viewed for 14 days loses its history; its latest price stays", function()
		Fresh()
		KeepOnly({ "i:9007" })
		local today, now = H.TodayKey(), H.HourKey()
		H.RecordScan("i:9007", 1500, 5, 2, today)
		H.RecordScan("i:9008", 2500, 5, 2, today)
		H.FlushHourly()
		KeepOnly({})
		H.PurgeOld(today, true, now)
		AssertEq(Records("prices", "i:9007")[today], nil, "the no longer relevant item loses its day")
		AssertEq(Latest("i:9007").lowest, 1500, "its latest price stays in the core")
		AssertEq(Latest("i:9008").lowest, 2500, "every other latest price stays in the core")
	end)

	Test("Names: the history store keeps no item names and no name accessor", function()
		Fresh()
		KeepOnly({ "i:9009" })
		H.RecordScan("i:9009", 900, 1, 1, H.TodayKey())
		H.FlushHourly()
		AssertEq(H.EnsureDB().itemMeta, nil, "no itemMeta table in the store")
		AssertEq(H.SaveMeta, nil, "SaveMeta is gone")
		AssertEq(H.GetMeta, nil, "GetMeta is gone")
	end)

	Test("Loading: the history is not loaded outside the Auction House and the Accounting window; the latest price serves", function()
		Fresh()
		KeepOnly({})
		local savedHistory = Agio.History365
		local loads = 0
		local savedAddons = _G.C_AddOns
		_G.C_AddOns = { LoadAddOn = function() loads = loads + 1 return true end }
		Agio.History365 = nil
		local ok, err = pcall(function()
			local today = H.TodayKey()
			TestPricebook.Set(TestAddonNs, { [13468] = { lowest = 10020, listings = 5, recent = 20664 } })
			Agio.AuctionScanner.RunPassiveScanForTests(today + 1)
			AssertEq(#Agio.PriceEngine.GetSeries("i:13468", "7D", today, H.HourKey()), 0, "no history: an empty chart")
			AssertEq(loads, 0, "the passive scan and the price reads never load the history addon")
		end)
		Agio.History365 = savedHistory
		_G.C_AddOns = savedAddons
		AssertTrue(ok, tostring(err))
	end)

	Test("Scan: a scan without units or listings keeps the ones stored for that day", function()
		Fresh()
		KeepOnly({ "i:9011" })
		local today = H.TodayKey()
		H.RecordScan("i:9011", 1000, 7, 3, today)
		H.RecordScan("i:9011", 1100, nil, nil, today)
		local mn, _, _, qty, auc = H.Unpack(Records("prices", "i:9011")[today])
		AssertEq(mn, 1100, "the new lowest price is stored")
		AssertEq(qty, 7, "the stored units are kept when the scan gives none")
		AssertEq(auc, 3, "the stored listings are kept when the scan gives none")
	end)

	-- The run's default rule (every item relevant) is put back for the files that follow.
	S.RegisterRelevanceRule("tests", function() return true end)
	S.InvalidateRelevance()
end
