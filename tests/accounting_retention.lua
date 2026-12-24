-- Offline tests for the accounting store of the saved-data-safety change (sections 3a and
-- 5): the retention of the movements and of the gold days (the window is the dataRetention preference: 90 days in Fresh,
-- and 30 days, forever and the 365-day default in their own tests), the packed ledger and item stats (round trip with
-- separators in the text), the packed store shape, the per-item stats
-- kept while the item is owned, forgetting a character, and the removal of the one-year period (an unknown key reads
-- as "30D").
-- Loaded by tests/run.lua, which passes its helpers.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio

	local T0 = 1795300000
	local NOW = T0 + 3600
	local DAY = 86400

	-- Runs fn with a fresh accounting store as the logged-in character "Ana Ruiz" (realm 3 Normal), and restores the
	-- globals and the store afterwards.
	local GLOBALS = { "UnitName", "GetRealmName", "UnitFactionGroup", "UnitGUID", "GetMoney" }
	local function Fresh(fn)
		local savedDB, savedTWDB = _G.AgioDB, Agio.db
		local saved = {}
		for _, name in ipairs(GLOBALS) do
			saved[name] = _G[name]
		end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		-- These tests were written for the 90-day window; the default (365D) is covered by tests/data_retention.lua.
		Agio.Config.Set("dataRetention", "90D")
		_G.UnitName = function() return "Ana", "Ruiz" end
		_G.GetRealmName = function() return "Realm 3 Normal" end
		_G.UnitFactionGroup = function() return "Horde" end
		_G.UnitGUID = function() return "Player-3-0A1" end
		_G.GetMoney = nil
		Agio.Characters.ResetSessionForTests()
		Agio.Characters.RegisterCurrent()
		Agio.Accounting.ResetForTests()

		local ok, err = pcall(fn)

		for _, name in ipairs(GLOBALS) do
			_G[name] = saved[name]
		end
		_G.AgioDB, Agio.db = savedDB, savedTWDB
		Agio.Characters.ResetSessionForTests()
		if not ok then
			error(err, 0)
		end
	end

	-- Captures the log events of fn: returns the list of { event, data } recorded while it runs.
	local function CaptureLog(fn)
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

	-- The stored text of a store, copied the way a saved variable is read back: a new table, the same strings.
	local function Reloaded(acc)
		local copy = { ledgerDays = {}, items = {},
			goldByChar = acc.goldByChar,
			goldDaily = acc.goldDaily, goldMoves = acc.goldMoves, expiredMails = {}, soldMails = {} }
		for day, text in pairs(acc.ledgerDays) do
			copy.ledgerDays[day] = text
		end
		for key, text in pairs(acc.items) do
			copy.items[key] = text
		end
		return copy
	end

	-- Stubs the owned items of the account (the inventory contract) for fn.
	local function WithOwned(owned, fn)
		local realTotals = Agio.Inventory.GetTotals
		Agio.Inventory.GetTotals = function()
			local totals = {}
			for _, key in ipairs(owned) do
				totals[key] = 3
			end
			return totals
		end
		local ok, err = pcall(fn)
		Agio.Inventory.GetTotals = realTotals
		if not ok then
			error(err, 0)
		end
	end

	Test("Retention: at login the movements older than 90 days are purged, the 89-day ones stay, and the purge is logged", function()
		Fresh(function()
			local A = Agio.Accounting
			A.RecordIncome("quest", nil, 100, NOW - 91 * DAY)
			A.RecordIncome("quest", nil, 200, NOW - 89 * DAY)
			A.RecordIncome("quest", nil, 300, NOW)
			AssertEq(#Agio.AccountingLedger.Entries(Agio.db.accounting), 3, "three movements before the purge")

			local captured = CaptureLog(function()
				A.PurgeRetention(NOW)
			end)
			local entries = Agio.AccountingLedger.Entries(Agio.db.accounting)
			AssertEq(#entries, 2, "the 91-day movement is purged")
			AssertEq(entries[1].total, 200, "the 89-day movement is kept")
			AssertEq(entries[2].total, 300, "today's movement is kept")
			local logged = nil
			for _, rec in ipairs(captured) do
				if rec.event == "retention.purge" then
					logged = rec.data
				end
			end
			AssertTrue(logged ~= nil, "the purge is logged")
			AssertEq(logged.movements, 1, "the log counts the movements removed")
			AssertEq(logged.days, 1, "the log counts the days removed")
			AssertTrue(type(logged.duration) == "number", "the log has the duration")
		end)
	end)

	Test("Retention: the 30D choice purges the movements older than 30 days and logs the window", function()
		Fresh(function()
			local A = Agio.Accounting
			Agio.Config.Set("dataRetention", "30D")
			A.RecordIncome("quest", nil, 100, NOW - 31 * DAY)
			A.RecordIncome("quest", nil, 200, NOW - 29 * DAY)
			local captured = CaptureLog(function()
				A.PurgeRetention(NOW)
			end)
			local entries = Agio.AccountingLedger.Entries(Agio.db.accounting)
			AssertEq(#entries, 1, "the 31-day movement is purged")
			AssertEq(entries[1].total, 200, "the 29-day movement is kept")
			local logged = nil
			for _, rec in ipairs(captured) do
				if rec.event == "retention.purge" then
					logged = rec.data
				end
			end
			AssertTrue(logged ~= nil, "the purge is logged")
			AssertEq(logged.retentionDays, 30, "the log names the window in days")
			AssertEq(logged.movements, 1, "the log counts the movement removed")
		end)
	end)

	Test("Retention: forever purges nothing, however old, and logs the skip at info", function()
		Fresh(function()
			local A = Agio.Accounting
			Agio.Config.Set("dataRetention", "forever")
			A.RecordIncome("quest", nil, 100, NOW - 2000 * DAY)
			A.RecordGoldSnapshot(nil, 5000, NOW - 2000 * DAY)
			local captured = CaptureLog(function()
				local removed = A.PurgeRetention(NOW)
				AssertEq(removed.movements, 0, "no movement is purged")
				AssertEq(removed.goldDays, 0, "no gold day is purged")
				AssertEq(removed.items, 0, "no item stats are forgotten")
			end)
			AssertEq(#Agio.AccountingLedger.Entries(Agio.db.accounting), 1, "the 2000-day movement stays")
			local skipped = nil
			for _, rec in ipairs(captured) do
				if rec.event == "retention.skipped" then
					skipped = rec.data
				end
			end
			AssertTrue(skipped ~= nil, "the skip is logged")
			AssertEq(skipped.retention, "forever", "the log names the choice")
		end)
	end)

	Test("Retention: the default is 365 days: a movement of 200 days stays, one of 400 days is purged", function()
		Fresh(function()
			local A = Agio.Accounting
			-- A profile with no saved choice reads the default (Fresh saves 90D, so the saved value is dropped here).
			Agio.db.dataRetention = nil
			AssertEq(Agio.Config.Get("dataRetention"), "365D", "the default when no choice is saved")
			A.RecordIncome("quest", nil, 100, NOW - 200 * DAY)
			A.RecordIncome("quest", nil, 200, NOW - 400 * DAY)
			A.PurgeRetention(NOW)
			local entries = Agio.AccountingLedger.Entries(Agio.db.accounting)
			AssertEq(#entries, 1, "the 400-day movement is purged")
			AssertEq(entries[1].total, 100, "the 200-day movement is kept")
		end)
	end)

	Test("Retention: the gold days older than 90 days are pruned, the recent ones stay", function()
		Fresh(function()
			local A = Agio.Accounting
			A.RecordGoldSnapshot(nil, 5000, NOW - 95 * DAY)
			A.RecordGoldSnapshot(nil, 6000, NOW - 10 * DAY)
			A.RecordGoldSnapshot(nil, 7000, NOW)
			local before = 0
			for _ in pairs(Agio.db.accounting.goldDaily) do
				before = before + 1
			end
			AssertEq(before, 3, "three gold days before the purge")

			local removed = A.PurgeRetention(NOW)
			AssertEq(removed.goldDays, 1, "the 95-day gold record is pruned")
			local after = 0
			for _ in pairs(Agio.db.accounting.goldDaily) do
				after = after + 1
			end
			AssertEq(after, 2, "the 10-day and today's gold records stay")
		end)
	end)

	Test("Retention: the packed ledger reads back every field, with separators, escapes and newlines in the text", function()
		Fresh(function()
			local A = Agio.Accounting
			Agio.db.accounting = Agio.db.accounting or {}
			Agio.AccountingLedger.Push(Agio.db.accounting, {
				ts = NOW - 60, day = Agio.LocalTime.DayOf(NOW - 60), char = "Ana|Ruiz\\x-realm", kind = "sale", itemKey = "i:77",
				name = "Caja|de\\nombre\nnueva", qty = 2, unitPrice = 300, total = 600, deposit = 10, bid = 500,
				consignment = 0, buyer = "Com|pra\\dor", labelArg = "Dest|ino", source = "ah|mail", sender = "Sen\nder",
			})
			A.RecordIncome("quest", nil, 40, NOW - 30)
			local entries = Agio.AccountingLedger.Entries(Agio.db.accounting)
			local first = entries[1]
			first.matched = 1
			Agio.AccountingLedger.Changed(Agio.db.accounting, first.day)

			-- A store read back from its strings: the same movements, fields and values.
			local fresh = Reloaded(Agio.db.accounting)
			local back = Agio.AccountingLedger.Entries(fresh)
			AssertEq(#back, 2, "both movements read back")
			local r = back[1]
			AssertEq(r.char, first.char, "char with a separator and a backslash")
			AssertEq(r.name, first.name, "name with a separator, a backslash and a newline")
			AssertEq(r.buyer, first.buyer, "buyer with separators")
			AssertEq(r.labelArg, "Dest|ino", "labelArg with a separator")
			AssertEq(r.source, "ah|mail", "source with a separator")
			AssertEq(r.sender, first.sender, "sender with a newline")
			AssertEq(r.kind, "sale", "kind")
			AssertEq(r.itemKey, "i:77", "itemKey")
			AssertEq(r.ts, NOW - 60, "ts")
			AssertEq(r.qty, 2, "qty")
			AssertEq(r.unitPrice, 300, "unitPrice")
			AssertEq(r.total, 600, "total")
			AssertEq(r.deposit, 10, "deposit")
			AssertEq(r.bid, 500, "bid")
			AssertEq(r.consignment, 0, "consignment")
			AssertEq(r.matched, 1, "the edit made in place is written back to the day")
			AssertEq(r.label, nil, "an absent optional text stays nil")
			AssertEq(back[2].label, entries[2].label, "the label of the second movement reads back")
			AssertEq(back[2].total, 40, "the second movement reads back")
		end)
	end)

	Test("Retention: removing a character keeps the other characters' gold points", function()
		Fresh(function()
			local A = Agio.Accounting
			A.RecordGoldSnapshot("Main-pve", 100, NOW - 300)
			A.RecordGoldSnapshot("Main-pve", 150, NOW - 250)
			A.RecordGoldSnapshot("Alt-pve", 50, NOW - 200)
			A.RecordGoldSnapshot("Alt-pve", 70, NOW - 150)
			A.RecordGoldSnapshot("Alt-pve", 60, NOW - 100)
			local function Count(charKey)
				local n = 0
				for _, m in ipairs(Agio.db.accounting.goldMoves) do
					if m.char == charKey then
						n = n + 1
					end
				end
				return n
			end
			AssertEq(Count("Main-pve"), 1, "one Main point before")
			AssertEq(Count("Alt-pve"), 2, "two Alt points before")

			A.ForgetCharacter("Alt-pve")
			AssertEq(Count("Alt-pve"), 0, "the forgotten character's points are gone")
			AssertEq(Count("Main-pve"), 1, "the other character's point is kept")
			AssertEq(Agio.db.accounting.goldByChar["Main-pve"].copper, 150, "its gold is kept")
		end)
	end)

	Test("Retention: item stats are kept while the item is owned and pruned once it is not owned and idle for 90 days", function()
		Fresh(function()
			local A = Agio.Accounting
			A.RecordBuy("i:500", "Owned Ore", 2, 2000, NOW - 100 * DAY)
			A.RecordBuy("i:501", "Idle Ore", 2, 2000, NOW - 100 * DAY)
			A.RecordBuy("i:502", "Recent Ore", 2, 4000, NOW - 10 * DAY)
			WithOwned({ "i:500" }, function()
				A.PurgeRetention(NOW)
			end)
			local owned = A.GetItemStats("i:500")
			AssertTrue(owned ~= nil, "the owned item keeps its stats, though its last movement is 100 days old")
			AssertEq(owned.avgCost, 1000, "its lifetime average cost is kept")
			AssertEq(A.GetItemStats("i:501"), nil, "the item not owned and idle for 90 days is pruned")
			AssertTrue(A.GetItemStats("i:502") ~= nil, "an item with a movement in the window keeps its stats")
			AssertEq(A.GetItemStats("i:502").avgCost, 2000, "its average cost")
		end)
	end)

	Test("Retention: 1A is gone from the periods and an unknown key reads as 30D in the period helpers and the gold chart", function()
		Fresh(function()
			local A = Agio.Accounting
			for _, p in ipairs(Agio.LocalTime.PERIODS) do
				AssertTrue(p ~= "1A", "the period list has no 1A")
			end
			AssertEq(Agio.LocalTime.NormalizePeriod("1A"), "30D", "a stored 1A reads as the unknown-key default 30D")
			AssertEq(Agio.LocalTime.PeriodCutoff("1A", NOW), Agio.LocalTime.PeriodCutoff("30D", NOW), "the 30D cutoff")
			A.RecordExpense("repair", nil, 500, NOW - 60 * DAY)
			A.RecordExpense("repair", nil, 900, NOW - 20 * DAY)
			AssertEq(Agio.AccountingWindow.Build(A.Store(), { period = "30D", char = "all", nowSec = NOW }).totals.expenses, 900,
				"the 30D window has the 20-day expense; the 60-day one is outside it")
			AssertEq(#A.GetGoldSeries("1A", Agio.LocalTime.DayOf(NOW)), 0, "the gold series of 1A has no points without gold")
			local f = assert(io.open("Agio/UI/DashboardFrame.lua", "r"))
			local dashboard = f:read("*a")
			f:close()
			AssertTrue(dashboard:find('"1A"', 1, true) == nil, "the Dashboard has no 1A range")
		end)
	end)

	Test("Retention: the window figures of a fixture are the same after the packed store is read back", function()
		Fresh(function()
			local A = Agio.Accounting
			A.RecordBuy("i:10", "Ash", 2, 2000, NOW - DAY)
			A.RecordSale("i:10", "Ash", 1, 1500, NOW - DAY / 2)
			A.RecordVendorBuy(nil, "Vendor thing", 1, 300, NOW - 100)
			A.RecordIncome("quest", nil, 700, NOW - 2 * DAY)
			A.RecordExpense("repair", nil, 200, NOW - 3 * DAY)

			local function Figures()
				return Agio.AccountingWindow.Build(A.Store(), { period = "90D", char = "all", nowSec = NOW })
			end
			local function ItemRow(f)
				for _, r in ipairs(f.items) do
					if r.itemKey == "i:10" then
						return r
					end
				end
				return nil
			end

			local f = Figures()
			AssertEq(f.totals.purchases, 2000 + 300, "purchases: the item and the NPC purchase")
			AssertEq(f.totals.nPurchases, 2, "two purchases")
			AssertEq(f.totals.sales, 1500, "sales")
			AssertEq(f.totals.nSales, 1, "one sale")
			AssertEq(f.totals.expenses, 200, "expenses: the repair")
			AssertEq(f.totals.net, 1500 - 2300 - 200, "net: sales minus purchases minus expenses")
			AssertEq(f.counts.other, 1, "the quest reward is an other movement, not in the net")
			local row = ItemRow(f)
			AssertTrue(row ~= nil, "the item has a row")
			AssertEq(row.bought, 2, "bought units")
			AssertEq(row.sold, 1, "sold units")
			AssertEq(row.avgBuy, 1000, "the average purchase price")
			AssertEq(row.avgSale, 1500, "the average sale price")
			AssertEq(row.gain, 1500 - 2000, "gain: received minus spent")

			local before = { totals = f.totals, row = { bought = row.bought, sold = row.sold, avgBuy = row.avgBuy, gain = row.gain } }
			-- The same store read back from its strings (what the client does at login).
			Agio.db.accounting = Reloaded(Agio.db.accounting)
			local f2 = Figures()
			AssertEq(f2.totals.purchases, before.totals.purchases, "purchases after the read back")
			AssertEq(f2.totals.sales, before.totals.sales, "sales after the read back")
			AssertEq(f2.totals.expenses, before.totals.expenses, "expenses after the read back")
			AssertEq(f2.totals.net, before.totals.net, "net after the read back")
			local row2 = ItemRow(f2)
			AssertTrue(row2 ~= nil, "the item has a row after the read back")
			AssertEq(row2.bought, before.row.bought, "bought after the read back")
			AssertEq(row2.sold, before.row.sold, "sold after the read back")
			AssertEq(row2.avgBuy, before.row.avgBuy, "average purchase price after the read back")
			AssertEq(row2.gain, before.row.gain, "gain after the read back")
		end)
	end)

	Test("Retention: a packed item stats text reads back the seven fields, and an absent item reads as nil", function()
		local Items = Agio.AccountingItems
		local st = Items.NewStats()
		st.boughtQty, st.boughtTotal, st.avgCost = 5, 8000, 1600
		st.soldQty, st.soldTotal, st.lostDeposit = 4, 12000, 75
		local text = Items.Pack(st)
		AssertEq(select(2, text:gsub("|", "|")), 6, "seven fields, six separators")
		local back = Items.Unpack(text)
		AssertEq(back.boughtQty, 5, "boughtQty")
		AssertEq(back.boughtTotal, 8000, "boughtTotal")
		AssertEq(back.avgCost, 1600, "avgCost")
		AssertEq(back.soldTotal, 12000, "soldTotal")
		AssertEq(back.lostDeposit, 75, "lostDeposit")
		AssertEq(back.lootedQty, nil, "lootedQty is not a field of the item")
		AssertEq(Items.Unpack(nil), nil, "no text, no stats")
		AssertEq(Items.Get({ items = {} }, "i:1"), nil, "an absent item has no stats")
	end)
end
