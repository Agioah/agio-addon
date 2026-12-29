-- Offline tests for the gold flows of the accounting (docs/spec/05-DASHBOARD-CONFIG-TOOLTIPS.md, "Gold flows" and "Gold
-- chart"), read through the accounting window figures (Agio.AccountingWindow): the deposit of a posting is an expense when
-- posted, the deposit returned with a sale is an ah_refund movement shown in Correo and not counted in the net result, the
-- deposit of an expired or cancelled auction is not returned, gold mailed between the player's own characters is a transfer
-- on both sides (shown in Todo only), the Hoy curve has one point per gold movement of today, and the net of a period is its
-- sales minus its purchases minus its expenses. Loaded by tests/run.lua, which passes its helpers.
return function(Test, AssertEq, AssertTrue)
	local Agio = _G.Agio
	local F = assert(loadfile("../tests/fixtures/inventory_fixtures.lua"))()
	local Chars = Agio.Characters

	local T0 = 1795300000
	local NOW = T0 + 3600
	local DAY = 86400

	-- Client globals the scenarios replace; every one is restored afterwards.
	local GLOBALS = {
		"time", "UnitName", "GetRealmName", "UnitFactionGroup", "UnitGUID", "GetMoney", "GetInboxNumItems",
		"GetInboxHeaderInfo", "GetInboxInvoiceInfo", "GetInboxItemLink", "GetInboxItem", "GetSendMailMoney",
	}

	-- Runs fn as the logged-in character "Ana Ruiz" of the realm of the registry, with the alt "Bruno Soto" registered
	-- as one of the player's characters, a fresh accounting store and the clock at NOW.
	local function Scenario(fn)
		local savedDB, savedTWDB = _G.AgioDB, Agio.db
		local saved = {}
		for _, name in ipairs(GLOBALS) do
			saved[name] = _G[name]
		end
		_G.AgioDB = nil
		Agio.db = nil
		Agio.Config.Init()
		Agio.ClearLog()
		_G.time = function() return NOW end
		_G.UnitName = function() return "Ana", "Ruiz" end
		_G.GetRealmName = function() return "Realm 3 Normal" end
		_G.UnitFactionGroup = function() return "Horde" end
		_G.UnitGUID = function() return "Player-1-0A1" end
		_G.GetMoney = nil
		Agio.Characters.ResetSessionForTests()
		Chars.RegisterCurrent()
		Agio.db.accountCharacters[F.ALT.key] = {
			name = F.ALT.name, realm = F.ALT.realm, realmKey = F.ALT.realmKey, guid = F.ALT.guid,
			faction = F.ALT.faction, seen = 1,
		}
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

	-- Stubs the header and the invoice of one inbox mail (index 1) for CaptureInboxTake.
	local function SetMail(header, invoice, link)
		_G.GetInboxHeaderInfo = function() return unpack(header) end
		_G.GetInboxInvoiceInfo = function() return unpack(invoice or {}) end
		_G.GetInboxItemLink = function() return link end
	end

	-- The accounting window figures of the account (all characters) for a period, as the Accounting window reads them.
	local function Figures(period)
		return Agio.AccountingWindow.Build(Agio.Accounting.Store(), { period = period or "7D", char = "all", nowSec = NOW })
	end

	-- The movements of the window rows of one kind, newest first (the order of the rows).
	local function RowsOfKind(rows, kind)
		local out = {}
		for _, r in ipairs(rows) do
			if r.kind == kind then
				out[#out + 1] = r
			end
		end
		return out
	end

	-- A sale mail of Ash (item 1) with its deposit: the bid 1000, the AH cut 50 and the deposit 150 come back in the gold
	-- (1100 = bid + deposit - cut). Returns the classified kind of the gold.
	local function SellAshWithDeposit(A, t)
		SetMail(
			{ nil, nil, "Casa de Subastas", "Vendido", 1100, 0, 29.5, 0, nil, nil, t - 100 },
			{ "seller", "Ash", "Comprador", 1000, 1000, 150, 50, nil, nil, nil, 1 },
			"item:1:0:0:0"
		)
		local cap = A.CaptureInboxTake(1, t)
		AssertTrue(cap ~= nil and cap.kind == "sale", "the sale mail is captured as a sale")
		return A.ClassifyAndRecordMoneyDelta(1100, { inMail = true }, t + 0.2)
	end

	-- Test F1: the posting's deposit is an expense when posted; the deposit that the sale mail returns is an ah_refund
	-- movement in Correo, shown with its amount and not counted in the net result. The sale is shown gross and the auction
	-- cut (50) is an expense.
	Test("Gold flows: the deposit of a posting is an expense, and the deposit returned with a sale is an ah_refund movement", function()
		Scenario(function()
			local A = Agio.Accounting
			A.RecordPost("i:1", "Ash", 1, 1000, 150, T0 - 300)
			local f = Figures()
			AssertEq(f.totals.expenses, 150, "posting the deposit is an expense at posting")
			AssertEq(f.totals.net, -150, "net: minus the deposit at posting")

			AssertEq(SellAshWithDeposit(A, T0), "sale", "the gold of the sale mail is classified as the sale")
			f = Figures()
			AssertEq(f.totals.sales, 1000, "sales: the gross sale price 1000 (the 50 cut is added to the net 950)")
			AssertEq(f.totals.nSales, 1, "one sale")
			AssertEq(f.totals.expenses, 150 + 50, "expenses: the posting deposit and the auction cut")
			local refund = RowsOfKind(f.rows, "ah_refund")
			AssertEq(#refund, 1, "the returned deposit is one ah_refund movement")
			AssertEq(refund[1].cat, "mail", "it is in the Correo category")
			AssertEq(refund[1].total, 150, "shown with its amount, as a plus")
			AssertEq(f.counts.mail, 1, "one mail movement in the counts")
			AssertEq(f.totals.net, 1000 - 150 - 50, "net: gross sale minus deposit minus cut")
			local sale = RowsOfKind(f.rows, "sale")
			AssertEq(#sale, 1, "one sale row")
			AssertEq(sale[1].total, 1000, "the sale row is the gross price")
		end)
	end)

	-- Test F2: an expired auction does not return its deposit: the deposit stays an expense, counted once (at posting). The
	-- expiration itself moves no money.
	Test("Gold flows: the deposit of an expired auction is not returned and stays an expense", function()
		Scenario(function()
			local A = Agio.Accounting
			A.RecordPost("i:1", "Ash", 1, 1000, 150, T0 - 300)
			A.RecordExpire("i:1", "Ash", 1, 150, T0 - 100)
			local f = Figures()
			AssertEq(f.totals.sales, 0, "nothing comes back")
			AssertEq(f.totals.expenses, 150, "the lost deposit is the posting's expense, counted once")
			AssertEq(f.totals.net, -150, "net keeps the lost deposit")
			AssertEq(#RowsOfKind(f.rows, "ah_refund"), 0, "no refund movement")
			local expired = RowsOfKind(f.rows, "expire")
			AssertEq(#expired, 1, "the expiration is a movement of its own")
			AssertEq(expired[1].cat, "exp", "in the Vencida category")
			AssertEq(expired[1].total, nil, "an expiration moves no money")
			AssertEq(f.totals.expired, 1, "one unit expired")
		end)
	end)

	-- Test F3: gold mailed to one of the player's own characters is a transfer: neither a sale nor an expense, on either
	-- side, and shown in Todo only. The postage is still an expense, and the sender of a received mail is kept on the
	-- ledger entry.
	Test("Gold flows: gold mailed between the player's own characters is a transfer on both sides", function()
		Scenario(function()
			local A = Agio.Accounting

			-- Sent to the alt: the 50 gold are a transfer, the 30 postage an expense.
			_G.GetSendMailMoney = function() return 5000 end
			A.CaptureSendMail("Bruno Soto", "Oro", T0)
			AssertEq(A.ClassifyAndRecordMoneyDelta(-5030, {}, T0 + 0.5), "transfer", "sent to an own character: a transfer")
			local f = Figures()
			AssertEq(f.totals.expenses, 30, "only the postage is an expense")
			AssertEq(f.totals.sales, 0, "the transfer is no sale")
			AssertEq(f.totals.net, -30, "net moves by the postage only")
			AssertEq(#RowsOfKind(f.rows, "transfer"), 1, "the transfer is recorded in the window")
			AssertEq(f.counts.other, 1, "the transfer is an other movement (shown in Todo only)")

			-- Received from the alt: a transfer too, and the sender is kept on the ledger entry.
			SetMail({ nil, nil, "Bruno Soto", "Oro de banco", 2000, 0, 29.0, 0, nil, nil, T0 + 90 }, nil)
			AssertEq(A.CaptureInboxTake(1, T0 + 100).kind, "mail_gold", "the mail gold is captured")
			AssertEq(A.ClassifyAndRecordMoneyDelta(2000, { inMail = true }, T0 + 100.2), "transfer", "received from an own character: a transfer")
			f = Figures()
			AssertEq(f.totals.sales, 0, "still no sale")
			AssertEq(f.totals.net, -30, "still only the postage")
			AssertEq(f.counts.other, 2, "both transfers are other movements")
			local received = nil
			for _, e in ipairs(Agio.AccountingLedger.EntriesOfKind(A.Store(), "transfer")) do
				if e.sender == "Bruno Soto" then
					received = e
				end
			end
			AssertTrue(received ~= nil, "the transfer received from the alt keeps its sender, so it can be matched")
		end)
	end)

	-- Test F4: gold mailed by another player is a mail movement (Correo, shown with its amount, not in the net result) and
	-- gold sent to another player is an expense.
	Test("Gold flows: gold mailed by another player is a mail movement, gold sent to another player is an expense", function()
		Scenario(function()
			local A = Agio.Accounting
			SetMail({ nil, nil, "Mule Zeta", "Pago", 700, 0, 29.0, 0, nil, nil, T0 + 90 }, nil)
			AssertEq(A.CaptureInboxTake(1, T0 + 100).kind, "mail_gold", "the mail gold is captured")
			AssertEq(A.ClassifyAndRecordMoneyDelta(700, { inMail = true }, T0 + 100.2), "mail_gold", "mail gold from another player")
			local f = Figures()
			local mail = RowsOfKind(f.rows, "mail_gold")
			AssertEq(#mail, 1, "one mail gold movement")
			AssertEq(mail[1].cat, "mail", "in the Correo category")
			AssertEq(mail[1].total, 700, "shown with its amount, as a plus")
			AssertEq(f.totals.net, 0, "the mail gold is not counted in the net result")

			_G.GetSendMailMoney = function() return 2000 end
			A.CaptureSendMail("Mule Zeta", "Pago", T0 + 200)
			AssertEq(A.ClassifyAndRecordMoneyDelta(-2000, {}, T0 + 200.5), "mail_sent", "sent to another player")
			f = Figures()
			AssertEq(f.totals.expenses, 2000, "the gold sent is an expense")
			AssertEq(f.totals.net, -2000, "net is minus the gold sent; the mail gold is not counted")
		end)
	end)

	-- Test G1: the gold curve is computed from current gold and the ledger cash movements: the newest point is current
	-- gold, and an older point subtracts the movements after it (a sale counts its net amount, not its gross).
	Test("Gold chart: Hoy plots the full 24 hours from current gold and the ledger cash movements", function()
		Scenario(function()
			local A = Agio.Accounting
			A.RecordGoldSnapshot(nil, 120000, NOW - 500)
			A.RecordBuy("i:1", "Ash", 1, 20000, NOW - 3000)
			A.RecordSale("i:1", "Ash", 1, 10000, NOW - 1000, { consignment = 500 })

			local series = A.GetGoldSeries("1D", Agio.LocalTime.DayOf(NOW), NOW)
			AssertEq(#series, 24, "the 24 hours of the window")
			AssertEq(series[24].account, 120000, "the last hour carries the current balance")
			AssertEq(series[1].account, 130000, "the opening hour subtracts the net cash movements (-10000) from current gold")
			AssertEq(series[24].character, 120000, "with one character the average per character is the account line")
			AssertEq(series[1].character, 130000, "the character line follows the same movements")
			local mine = A.GetGoldSeries("1D", Agio.LocalTime.DayOf(NOW), NOW, A.GetCharKey())
			AssertEq(mine[24].character, 120000, "the selected character line")
			AssertEq(mine[1].character, 130000, "with the selected character's movements")
		end)
	end)

	-- Test G2: no movements leave the line flat at the current gold.
	Test("Gold chart: with no movements the 24-hour window repeats the current gold", function()
		Scenario(function()
			local A = Agio.Accounting
			A.RecordGoldSnapshot(nil, 130000, NOW - 1000)
			local series = A.GetGoldSeries("1D", Agio.LocalTime.DayOf(NOW), NOW)
			AssertEq(#series, 24, "24 hourly points")
			AssertEq(series[24].account, 130000, "the current balance")
			AssertEq(series[1].account, 130000, "the same balance across the window")
		end)
	end)

	-- Test G3: 7D keeps one point per day of the seven-day window; a day subtracts the ledger movements of the later days.
	Test("Gold chart: 7D plots the full seven days from current gold and the daily cash movements", function()
		Scenario(function()
			local A = Agio.Accounting
			local d0 = Agio.LocalTime.DayOf(NOW)
			A.RecordGoldSnapshot(nil, 150000, NOW)
			A.RecordIncome("quest", nil, 20000, NOW - 3600)
			local series = A.GetGoldSeries("7D", d0)
			AssertEq(#series, 7, "the seven days of the window")
			AssertEq(series[6].account, 130000, "yesterday subtracts today's 20000 income")
			AssertEq(series[7].account, 150000, "today's gold")
			AssertEq(series[6].character, 130000, "the character line")
		end)
	end)

	-- Test G4: the character line is the selected character's gold, and the average per character when all are chosen.
	Test("Gold chart: the character line is the selected character or the average per character", function()
		Scenario(function()
			local A = Agio.Accounting
			local k1 = A.GetCharKey()
			local k2 = k1:gsub("^[^%-]+", "Bruno")
			A.RecordGoldSnapshot(k1, 100000, NOW - 5000)
			A.RecordGoldSnapshot(k2, 50000, NOW - 5000)
			A.RecordBuy("i:1", "Ash", 1, 20000, NOW - 1000)
			A.RecordIncome("quest", nil, 10000, NOW - 500)
			local d0 = Agio.LocalTime.DayOf(NOW)
			local all = A.GetGoldSeries("7D", d0, NOW, "all")
			AssertEq(all[1].account, 160000, "the account line at the opening day")
			AssertEq(all[7].account, 150000, "the account line today")
			AssertEq(all[1].character, 80000, "the average per character at the opening day")
			AssertEq(all[7].character, 75000, "the average per character today")
			local one = A.GetGoldSeries("7D", d0, NOW, k1)
			AssertEq(one[1].account, 160000, "the account line is the same with a character filter")
			AssertEq(one[1].character, 110000, "the selected character's opening gold")
			AssertEq(one[7].character, 100000, "the selected character's gold today")
			local other = A.GetGoldSeries("7D", d0, NOW, k2)
			AssertEq(other[1].character, 50000, "a character with no movements keeps its gold")
			AssertEq(other[7].character, 50000, "today too")
		end)
	end)

	-- Tests G5: GetCurrentGold covers one character, all characters, realm isolation, live GetMoney(), missing data,
	-- equality with the last point of GetGoldSeries, and forgotten characters.
	Test("Current gold: one character, all, realm filter, live money, no data, chart match, and forgotten character", function()
		Scenario(function()
			local A = Agio.Accounting
			local k1 = A.GetCharKey()
			local k2 = k1:gsub("^[^%-]+", "Bruno")
			local otherRealm = "Clara-OtherRealm"
			local missingChar = k1:gsub("^[^%-]+", "Ghost")
			local d0 = Agio.LocalTime.DayOf(NOW)

			A.RecordGoldSnapshot(k1, 100000, NOW - 500)
			A.RecordGoldSnapshot(k2, 50000, NOW - 200)
			A.RecordGoldSnapshot(otherRealm, 999999, NOW - 100)

			-- One character
			local one = A.GetCurrentGold(k2)
			AssertEq(one.copper, 50000, "one character gold")
			AssertEq(one.characters, 1, "one character count")
			AssertEq(one.updatedAt, nil, "GetCurrentGold does not return updatedAt")

			-- All characters (other realm excluded)
			local all = A.GetCurrentGold("all")
			AssertEq(all.copper, 150000, "all characters sum excludes other realm")
			AssertEq(all.characters, 2, "all characters count excludes other realm")
			AssertEq(all.updatedAt, nil, "all characters does not return updatedAt")

			-- Matches the last point of GetGoldSeries
			local sAll = A.GetGoldSeries("7D", d0, NOW, "all")
			AssertEq(all.copper, sAll[#sAll].account, "all current gold equals last account point of chart")
			local sOne = A.GetGoldSeries("7D", d0, NOW, k2)
			AssertEq(one.copper, sOne[#sOne].character, "character current gold equals last character point of chart")

			-- Character without data
			local none = A.GetCurrentGold(missingChar)
			AssertEq(none.copper, nil, "missing character returns nil copper")
			AssertEq(none.characters, 0, "missing character count is 0")
			AssertEq(none.updatedAt, nil, "missing character does not return updatedAt")

			-- Live GetMoney() for the present character
			_G.GetMoney = function() return 175000 end
			local liveSelf = A.GetCurrentGold(k1)
			AssertEq(liveSelf.copper, 175000, "present character uses live GetMoney")
			local liveAll = A.GetCurrentGold("all")
			AssertEq(liveAll.copper, 225000, "all characters uses live GetMoney for present character")
			local sLive = A.GetGoldSeries("7D", d0, NOW, "all")
			AssertEq(liveAll.copper, sLive[#sLive].account, "live all gold equals last account point of chart")
			_G.GetMoney = nil

			-- Forgotten character is no longer counted
			A.ForgetCharacter(k2)
			local afterForget = A.GetCurrentGold("all")
			AssertEq(afterForget.copper, 100000, "forgotten character is excluded from all sum")
			AssertEq(afterForget.characters, 1, "forgotten character is excluded from count")
			local forgottenOne = A.GetCurrentGold(k2)
			AssertEq(forgottenOne.copper, nil, "forgotten character returns nil copper")
		end)
	end)

	-- Test N1: the totals of each period come from the movements of that period over the kept ledger (no running total is
	-- stored): the expenses are the repairs and the posting deposits, the net is minus the expenses here (no sale), and the
	-- quest rewards are other movements. The expected figures are computed from the movements the test wrote, not read back
	-- from the window.
	Test("Gold flows: the period totals are the movements of the period, over the kept ledger", function()
		Scenario(function()
			local A = Agio.Accounting
			local movements = {} -- { ts, amount, kind }
			local function Track(ts, amount, kind)
				movements[#movements + 1] = { ts = ts, amount = amount, kind = kind }
			end

			-- Real API calls: one quest reward and two expenses spread over the window.
			A.RecordIncome("quest", nil, 300, NOW - 2 * DAY)
			Track(NOW - 2 * DAY, 300, "quest")
			A.RecordExpense("repair", nil, 500, NOW - 6 * DAY)
			Track(NOW - 6 * DAY, 500, "repair")
			A.RecordPost("i:1", "Ash", 1, 1000, 150, NOW - 20 * DAY)
			Track(NOW - 20 * DAY, 150, "post")

			-- The volume of the no-cap check (the ledger had a 2000-entry cap before commit 7364c0c): 2000 quest rewards
			-- of 1 copper, from today to 89 days back. They are written through the store's own write
			-- (Agio.AccountingLedger.Push, the one RecordIncome ends in): a RecordIncome per movement would also emit
			-- ACCOUNTING_UPDATED to the Dashboards that earlier tests left open, and each one reads the whole ledger.
			local acc = A.Store()
			for i = 1, 2000 do
				local ts = NOW - ((i % 90) * DAY) - i
				Agio.AccountingLedger.Push(acc, {
					ts = ts, day = Agio.LocalTime.DayOf(ts), char = A.GetCharKey(), kind = "quest", itemKey = "", label = "quest",
					qty = 1, unitPrice = 1, total = 1, deposit = 0,
				})
				Track(ts, 1, "quest")
			end
			AssertEq(#Agio.AccountingLedger.Entries(acc), 2003, "the ledger has no cap: every entry is kept")
			AssertEq(acc.net, nil, "no running total is stored")

			local span = { ["1D"] = DAY, ["7D"] = 7 * DAY, ["30D"] = 30 * DAY, ["90D"] = 90 * DAY }
			local others = {}
			for _, period in ipairs({ "1D", "7D", "30D", "90D" }) do
				local since = NOW - span[period]
				local wantExpense, wantOther = 0, 0
				for _, m in ipairs(movements) do
					if m.ts >= since and m.ts <= NOW then
						if m.kind == "quest" then
							wantOther = wantOther + 1
						else
							wantExpense = wantExpense + m.amount
						end
					end
				end
				local f = Agio.AccountingWindow.Build(acc, { period = period, char = "all", nowSec = NOW })
				AssertEq(f.totals.expenses, wantExpense, period .. ": the expenses of the period")
				AssertEq(f.totals.net, -wantExpense, period .. ": the net is minus the expenses (no sale in this fixture)")
				AssertEq(f.counts.other, wantOther, period .. ": the quest rewards are other movements")
				others[#others + 1] = f.counts.other
			end
			AssertTrue(others[1] < others[2] and others[2] < others[3] and others[3] < others[4],
				"the periods are nested: each longer period holds more movements")
		end)
	end)

	Test("Ledger.Compact: keeps today detailed and compacts past days by kind/item/char", function()
		Scenario(function()
			local acc = Agio.Accounting.Store()
			local L = Agio.AccountingLedger
			local now = 1700000000
			local yesterday = now - 86400
			L.Push(acc, { ts = yesterday - 100, char = "A-Realm", kind = "buy", itemKey = "i:2589", name = "Linen Cloth", qty = 200, unitPrice = 100, total = 20000, deposit = 0 })
			L.Push(acc, { ts = yesterday - 50, char = "A-Realm", kind = "buy", itemKey = "i:2589", name = "Linen Cloth", qty = 200, unitPrice = 120, total = 24000, deposit = 0 })
			L.Push(acc, { ts = yesterday - 20, char = "A-Realm", kind = "sale", itemKey = "i:2589", name = "Linen Cloth", qty = 50, unitPrice = 200, total = 10000, deposit = 0, consignment = 500 })
			L.Push(acc, { ts = yesterday - 10, char = "A-Realm", kind = "sale", itemKey = "i:2589", name = "Linen Cloth", qty = 50, unitPrice = 200, total = 10000, deposit = 0, consignment = 500 })
			L.Push(acc, { ts = now - 100, char = "A-Realm", kind = "buy", itemKey = "i:2589", name = "Linen Cloth", qty = 100, unitPrice = 110, total = 11000, deposit = 0 })
			L.Push(acc, { ts = now - 50, char = "A-Realm", kind = "buy", itemKey = "i:2589", name = "Linen Cloth", qty = 100, unitPrice = 110, total = 11000, deposit = 0 })

			local function WindowOf()
				return Agio.AccountingWindow.Build(acc, { period = "7D", char = "all", nowSec = now })
			end
			local before = WindowOf()
			local cDays, rBefore, rAfter = L.Compact(acc, now)
			AssertEq(cDays, 1, "one past day compacted")
			AssertEq(rBefore, 4, "four rows before on past day")
			AssertEq(rAfter, 2, "two rows after on past day (buy + sale)")

			local cDays2 = L.Compact(acc, now)
			AssertEq(cDays2, 0, "idempotent on second run")

			local entries = L.Entries(acc)
			AssertEq(#entries, 4, "2 compacted past rows + 2 detailed today rows")
			local after = WindowOf()
			AssertEq(after.totals.sales, before.totals.sales, "sales preserved")
			AssertEq(after.totals.purchases, before.totals.purchases, "purchases preserved")
			AssertEq(after.totals.net, before.totals.net, "net preserved")
			AssertEq(after.items[1].sold, before.items[1].sold, "units sold preserved")
			AssertEq(after.items[1].bought, before.items[1].bought, "units bought preserved")
			AssertEq(after.items[1].received, before.items[1].received, "money received per item preserved")
			AssertEq(after.items[1].spent, before.items[1].spent, "money spent per item preserved")
		end)
	end)

	Test("Mail accounting: two identical sold mails record both after index shift, and failed takes are not marked before gold arrives", function()
		Scenario(function()
			local A = Agio.Accounting
			local mails = {
				{
					header = { nil, nil, "Casa de Subastas", "Vendido", 950, 0, 29.5, 0, nil, nil, T0 - 50 },
					invoice = { "seller", "Ash", "Comprador", 1000, 1000, 0, 50, nil, nil, nil, 1 },
					link = "item:1:0:0:0",
				},
				{
					header = { nil, nil, "Casa de Subastas", "Vendido", 950, 0, 29.5, 0, nil, nil, T0 - 50 },
					invoice = { "seller", "Ash", "Comprador", 1000, 1000, 0, 50, nil, nil, nil, 1 },
					link = "item:1:0:0:0",
				},
			}
			_G.GetInboxNumItems = function() return #mails, #mails end
			_G.GetInboxHeaderInfo = function(i) return unpack(mails[i] and mails[i].header or {}) end
			_G.GetInboxInvoiceInfo = function(i) return unpack(mails[i] and mails[i].invoice or {}) end
			_G.GetInboxItemLink = function(i) return mails[i] and mails[i].link or nil end

			-- Failed take on mail 1 (no PLAYER_MONEY): must NOT mark soldMails, so a retry later succeeds.
			AssertTrue(A.CaptureInboxTake(1, T0) ~= nil, "initial capture succeeds")
			AssertTrue(A.CaptureInboxTake(1, T0 + 10) ~= nil, "retry after TTL still succeeds when gold never arrived")
			AssertEq(A.ClassifyAndRecordMoneyDelta(950, { inMail = true }, T0 + 10.2), "sale", "first sale recorded on gold arrival")

			-- Mail 1 leaves the inbox; mail 2 shifts to index 1 and must also be recorded.
			table.remove(mails, 1)
			A.RefreshExpiredSnapshot()
			AssertTrue(A.CaptureInboxTake(1, T0 + 20) ~= nil, "identical shifted mail at index 1 is not skipped")
			AssertEq(A.ClassifyAndRecordMoneyDelta(950, { inMail = true }, T0 + 20.2), "sale", "second sale recorded on gold arrival")
			AssertEq(Figures().totals.nSales, 2, "both identical sold mails recorded")

			-- Same mail still sitting in inbox after gold arrived is deduplicated even if an unrelated mail shifts its index.
			table.insert(mails, 1, {
				header = { nil, nil, "Amigo", "Hola", 0, 0, 29.0, 0, nil, nil, T0 - 10 },
				invoice = {},
			})
			AssertEq(A.CaptureInboxTake(2, T0 + 30), nil, "re-taking already-recorded mail after index shift is skipped")
		end)
	end)

	Test("Mail accounting: expired mails defer recording until confirmed removed and record both identical mails after index shift", function()
		Scenario(function()
			local A = Agio.Accounting
			A.RecordPost("i:1", "Ash", 1, 1000, 150, T0 - 300)
			A.RecordPost("i:1", "Ash", 1, 1000, 150, T0 - 290)
			local expSubject = string.format(_G.AUCTION_EXPIRED_MAIL_SUBJECT, "Ash")
			local mails = {
				{ sender = "Casa de Subastas", subject = expSubject, daysLeft = 29.5, hasItem = 1, textCreated = T0 - 50, itemName = "Ash", link = "item:1:0:0:0", count = 1 },
				{ sender = "Casa de Subastas", subject = expSubject, daysLeft = 29.5, hasItem = 1, textCreated = T0 - 50, itemName = "Ash", link = "item:1:0:0:0", count = 1 },
			}
			_G.GetInboxNumItems = function() return #mails, #mails end
			_G.GetInboxHeaderInfo = function(i)
				local m = mails[i]
				if not m then return nil end
				return nil, nil, m.sender, m.subject, 0, 0, m.daysLeft, m.hasItem, nil, nil, m.textCreated
			end
			_G.GetInboxInvoiceInfo = function() return nil end
			_G.GetInboxItemLink = function(i) return mails[i] and mails[i].link or nil end
			_G.GetInboxItem = function(i, slot)
				local m = mails[i]
				if not m or slot ~= 1 or (m.hasItem or 0) <= 0 then return nil end
				return m.itemName, 1, nil, m.count
			end

			A.RefreshExpiredSnapshot()
			-- Attempted take that fails (attachment remains in inbox on MAIL_INBOX_UPDATE): nothing recorded.
			AssertTrue(A.CaptureInboxTake(1, NOW - 2) ~= nil, "first expired capture queued")
			A.RefreshExpiredSnapshot()
			AssertEq(#RowsOfKind(Figures().rows, "expire"), 0, "unremoved attachment does not record expiration")

			-- Retry succeeds and mail 1 leaves the inbox: first expiration recorded.
			AssertTrue(A.CaptureInboxTake(1, NOW - 1) ~= nil, "retry capture queued")
			table.remove(mails, 1)
			A.RefreshExpiredSnapshot()
			AssertEq(#RowsOfKind(Figures().rows, "expire"), 1, "first expiration recorded after removal")

			-- Mail 2 shifted to index 1: take and remove it -> second expiration recorded too.
			AssertTrue(A.CaptureInboxTake(1, NOW) ~= nil, "shifted second expired mail capture queued")
			table.remove(mails, 1)
			A.RefreshExpiredSnapshot()
			local expires = RowsOfKind(Figures().rows, "expire")
			AssertEq(#expires, 2, "both identical expired mails recorded")
			AssertEq(Figures().totals.expired, 2, "two expired units")
		end)
	end)
end
